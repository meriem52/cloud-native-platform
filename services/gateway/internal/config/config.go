// Package config loads gateway configuration from the environment.
package config

import (
	"fmt"
	"net/url"
	"os"
	"strconv"
	"time"
)

// Route maps a public path prefix to an upstream service.
type Route struct {
	Prefix   string
	Upstream *url.URL
}

// Config holds gateway settings.
type Config struct {
	Port            int
	Routes          []Route
	RatePerSecond   float64
	Burst           int
	UpstreamTimeout time.Duration
	ShutdownTimeout time.Duration
}

// Load reads the configuration. Upstream URLs come from CATALOG_URL, ORDERS_URL, INVENTORY_URL and
// ANALYTICS_URL.
func Load() (Config, error) {
	cfg := Config{
		Port:            envInt("PORT", 8080),
		RatePerSecond:   envFloat("RATE_LIMIT_RPS", 20),
		Burst:           envInt("RATE_LIMIT_BURST", 40),
		UpstreamTimeout: envDuration("UPSTREAM_TIMEOUT", 5*time.Second),
		ShutdownTimeout: envDuration("SHUTDOWN_TIMEOUT", 15*time.Second),
	}
	upstreams := []struct{ prefix, env, def string }{
		{"/api/catalog/", "CATALOG_URL", "http://catalog:8080"},
		{"/api/orders/", "ORDERS_URL", "http://orders:8080"},
		{"/api/inventory/", "INVENTORY_URL", "http://inventory:8080"},
		{"/api/analytics/", "ANALYTICS_URL", "http://analytics:8080"},
	}
	for _, u := range upstreams {
		raw := os.Getenv(u.env)
		if raw == "" {
			raw = u.def
		}
		parsed, err := url.Parse(raw)
		if err != nil || parsed.Scheme == "" || parsed.Host == "" {
			return cfg, fmt.Errorf("invalid %s %q", u.env, raw)
		}
		cfg.Routes = append(cfg.Routes, Route{Prefix: u.prefix, Upstream: parsed})
	}
	if cfg.RatePerSecond <= 0 || cfg.Burst <= 0 {
		return cfg, fmt.Errorf("rate limit must be positive (rps=%v burst=%d)", cfg.RatePerSecond, cfg.Burst)
	}
	return cfg, nil
}

func envInt(key string, def int) int {
	if v, err := strconv.Atoi(os.Getenv(key)); err == nil {
		return v
	}
	return def
}

func envFloat(key string, def float64) float64 {
	if v, err := strconv.ParseFloat(os.Getenv(key), 64); err == nil {
		return v
	}
	return def
}

func envDuration(key string, def time.Duration) time.Duration {
	if v, err := time.ParseDuration(os.Getenv(key)); err == nil {
		return v
	}
	return def
}
