// Command orders runs the ShopFlow order management service.
package main

import (
	"context"
	"errors"
	"fmt"
	"log/slog"
	"net/http"
	"os"
	"os/signal"
	"sync"
	"syscall"
	"time"

	"github.com/jackc/pgx/v5/pgxpool"

	"github.com/meriem52/cloud-native-platform/services/orders/internal/config"
	"github.com/meriem52/cloud-native-platform/services/orders/internal/events"
	"github.com/meriem52/cloud-native-platform/services/orders/internal/httpapi"
	"github.com/meriem52/cloud-native-platform/services/orders/internal/order"
	"github.com/meriem52/cloud-native-platform/services/orders/internal/postgres"
	"github.com/meriem52/cloud-native-platform/services/orders/internal/telemetry"
)

// version is injected at build time with -ldflags "-X main.version=...".
var version = "dev"

func main() {
	if err := run(); err != nil {
		fmt.Fprintln(os.Stderr, err)
		os.Exit(1)
	}
}

func run() error {
	cfg, err := config.Load()
	if err != nil {
		return err
	}
	logger := slog.New(telemetry.NewLogHandler(slog.NewJSONHandler(os.Stdout, &slog.HandlerOptions{Level: cfg.LogLevel}))).
		With("service", "orders", "version", version)

	shutdownTelemetry, err := telemetry.Setup(context.Background(), "orders", version)
	if err != nil {
		return fmt.Errorf("init telemetry: %w", err)
	}
	defer func() { _ = shutdownTelemetry(context.Background()) }()
	logger.Info("telemetry", "otlp_export", telemetry.Enabled())

	ctx, stop := signal.NotifyContext(context.Background(), syscall.SIGINT, syscall.SIGTERM)
	defer stop()

	// Storage: PostgreSQL (with transactional outbox) or in-memory for local development.
	var (
		repo order.Repository
		pool *pgxpool.Pool
	)
	if cfg.DatabaseURL != "" {
		if err := postgres.Migrate(cfg.DatabaseURL); err != nil {
			return err
		}
		if pool, err = pgxpool.New(ctx, cfg.DatabaseURL); err != nil {
			return fmt.Errorf("connect to database: %w", err)
		}
		defer pool.Close()
		repo = postgres.New(pool)
		logger.Info("using PostgreSQL storage with transactional outbox")
	} else {
		repo = order.NewMemoryRepository()
		logger.Warn("DATABASE_URL not set, using in-memory storage")
	}

	var (
		background sync.WaitGroup
		opts       []httpapi.Option
	)
	if cfg.NATSURL != "" {
		connectCtx, cancel := context.WithTimeout(ctx, 10*time.Second)
		pub, err := events.Connect(connectCtx, cfg.NATSURL, cfg.NATSStreamReplicas)
		cancel()
		if err != nil {
			return err
		}
		defer pub.Close()

		if pool != nil {
			// Events are written to the outbox in the order transaction and relayed here.
			relay := postgres.NewRelay(pool, pub, logger)
			background.Go(func() { relay.Run(ctx) })
		} else {
			// No database, no outbox: publish directly after the in-memory write.
			opts = append(opts, httpapi.WithPublisher(pub))
		}
		background.Go(func() {
			// Creating the consumer can fail while the NATS cluster elects a leader: retry.
			for ctx.Err() == nil {
				if err := events.ConsumeInventoryResults(ctx, pub.JetStream(), repo, logger); err != nil {
					logger.Error("inventory results consumer failed, retrying", "error", err)
					select {
					case <-ctx.Done():
					case <-time.After(2 * time.Second):
					}
				}
			}
		})
		// Readiness also checks the broker connection.
		opts = append(opts, httpapi.WithReadinessCheck("event bus", pub))
		logger.Info("event-driven mode enabled", "stream", events.StreamName, "replicas", cfg.NATSStreamReplicas)
	} else {
		logger.Warn("NATS_URL not set, domain events are disabled")
	}

	api := httpapi.New(repo, logger, opts...)
	srv := &http.Server{
		Addr:              fmt.Sprintf(":%d", cfg.Port),
		Handler:           telemetry.Middleware("orders", api.Handler()),
		ReadTimeout:       cfg.ReadTimeout,
		ReadHeaderTimeout: cfg.ReadTimeout,
		WriteTimeout:      cfg.WriteTimeout,
		IdleTimeout:       60 * time.Second,
	}

	errCh := make(chan error, 1)
	go func() {
		logger.Info("listening", "addr", srv.Addr)
		if err := srv.ListenAndServe(); err != nil && !errors.Is(err, http.ErrServerClosed) {
			errCh <- err
		}
		close(errCh)
	}()

	select {
	case err := <-errCh:
		return err
	case <-ctx.Done():
	}

	// Fail readiness first so the load balancer drains traffic, then shut down.
	api.SetReady(false)
	logger.Info("shutting down")
	shutdownCtx, cancel := context.WithTimeout(context.Background(), cfg.ShutdownTimeout)
	defer cancel()
	err = srv.Shutdown(shutdownCtx)
	background.Wait()
	return err
}
