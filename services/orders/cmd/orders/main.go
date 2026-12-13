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
	"syscall"
	"time"

	"github.com/jackc/pgx/v5/pgxpool"

	"github.com/meriem52/cloud-native-platform/services/orders/internal/config"
	"github.com/meriem52/cloud-native-platform/services/orders/internal/events"
	"github.com/meriem52/cloud-native-platform/services/orders/internal/httpapi"
	"github.com/meriem52/cloud-native-platform/services/orders/internal/order"
	"github.com/meriem52/cloud-native-platform/services/orders/internal/postgres"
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
	logger := slog.New(slog.NewJSONHandler(os.Stdout, &slog.HandlerOptions{Level: cfg.LogLevel})).
		With("service", "orders", "version", version)

	repo, closeRepo, err := newRepository(cfg, logger)
	if err != nil {
		return err
	}
	defer closeRepo()

	publisher, closePublisher, err := newPublisher(cfg, logger)
	if err != nil {
		return err
	}
	defer closePublisher()

	api := httpapi.New(repo, logger, httpapi.WithPublisher(publisher))
	srv := &http.Server{
		Addr:              fmt.Sprintf(":%d", cfg.Port),
		Handler:           api.Handler(),
		ReadTimeout:       cfg.ReadTimeout,
		ReadHeaderTimeout: cfg.ReadTimeout,
		WriteTimeout:      cfg.WriteTimeout,
		IdleTimeout:       60 * time.Second,
	}

	ctx, stop := signal.NotifyContext(context.Background(), syscall.SIGINT, syscall.SIGTERM)
	defer stop()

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
	return srv.Shutdown(shutdownCtx)
}

// newRepository selects PostgreSQL when DATABASE_URL is set, in-memory storage otherwise.
func newRepository(cfg config.Config, logger *slog.Logger) (order.Repository, func(), error) {
	if cfg.DatabaseURL == "" {
		logger.Warn("DATABASE_URL not set, using in-memory storage")
		return order.NewMemoryRepository(), func() {}, nil
	}
	if err := postgres.Migrate(cfg.DatabaseURL); err != nil {
		return nil, nil, err
	}
	pool, err := pgxpool.New(context.Background(), cfg.DatabaseURL)
	if err != nil {
		return nil, nil, fmt.Errorf("connect to database: %w", err)
	}
	logger.Info("using PostgreSQL storage")
	return postgres.New(pool), pool.Close, nil
}

// newPublisher connects to NATS JetStream when NATS_URL is set, otherwise events are dropped.
func newPublisher(cfg config.Config, logger *slog.Logger) (events.Publisher, func(), error) {
	if cfg.NATSURL == "" {
		logger.Warn("NATS_URL not set, domain events are disabled")
		return events.NoopPublisher{}, func() {}, nil
	}
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	pub, err := events.Connect(ctx, cfg.NATSURL)
	if err != nil {
		return nil, nil, err
	}
	logger.Info("publishing domain events to NATS JetStream", "stream", events.StreamName)
	return pub, pub.Close, nil
}
