// Package config loads service configuration from the environment (12-factor).
package config

import (
	"fmt"
	"log/slog"
	"os"
	"strconv"
	"time"
)

// Config holds runtime settings for the orders service.
type Config struct {
	Port            int
	LogLevel        slog.Level
	ShutdownTimeout time.Duration
	ReadTimeout     time.Duration
	WriteTimeout    time.Duration
	// DatabaseURL selects the PostgreSQL store when set; otherwise orders are kept in memory.
	DatabaseURL string
	// NATSURL enables publishing of domain events to NATS JetStream when set.
	NATSURL string
	// NATSStreamReplicas is the number of copies of the ORDERS stream (1 on a single server).
	NATSStreamReplicas int
}

// Load reads configuration from environment variables, applying defaults.
func Load() (Config, error) {
	cfg := Config{
		Port:            8080,
		LogLevel:        slog.LevelInfo,
		ShutdownTimeout: 15 * time.Second,
		ReadTimeout:     5 * time.Second,
		WriteTimeout:    10 * time.Second,

		NATSStreamReplicas: 1,
	}

	if v := os.Getenv("PORT"); v != "" {
		p, err := strconv.Atoi(v)
		if err != nil || p < 1 || p > 65535 {
			return cfg, fmt.Errorf("invalid PORT %q", v)
		}
		cfg.Port = p
	}
	if v := os.Getenv("LOG_LEVEL"); v != "" {
		if err := cfg.LogLevel.UnmarshalText([]byte(v)); err != nil {
			return cfg, fmt.Errorf("invalid LOG_LEVEL %q: %w", v, err)
		}
	}
	cfg.DatabaseURL = os.Getenv("DATABASE_URL")
	cfg.NATSURL = os.Getenv("NATS_URL")
	if v := os.Getenv("NATS_STREAM_REPLICAS"); v != "" {
		// JetStream accepts up to 5 replicas; even counts add a copy without tolerating more failures.
		n, err := strconv.Atoi(v)
		if err != nil || (n != 1 && n != 3 && n != 5) {
			return cfg, fmt.Errorf("invalid NATS_STREAM_REPLICAS %q: want 1, 3 or 5", v)
		}
		cfg.NATSStreamReplicas = n
	}
	if v := os.Getenv("SHUTDOWN_TIMEOUT"); v != "" {
		d, err := time.ParseDuration(v)
		if err != nil {
			return cfg, fmt.Errorf("invalid SHUTDOWN_TIMEOUT %q: %w", v, err)
		}
		cfg.ShutdownTimeout = d
	}
	return cfg, nil
}
