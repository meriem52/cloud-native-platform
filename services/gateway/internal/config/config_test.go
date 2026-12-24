package config

import (
	"testing"
	"time"
)

func TestLoad(t *testing.T) {
	t.Setenv("ORDERS_URL", "http://localhost:9001")
	t.Setenv("RATE_LIMIT_RPS", "5")
	t.Setenv("UPSTREAM_TIMEOUT", "2s")
	cfg, err := Load()
	if err != nil {
		t.Fatal(err)
	}
	if len(cfg.Routes) != 4 || cfg.Routes[1].Upstream.Host != "localhost:9001" || cfg.Routes[0].Upstream.Host != "catalog:8080" ||
		cfg.Routes[3].Prefix != "/api/analytics/" || cfg.Routes[3].Upstream.Host != "analytics:8080" {
		t.Fatalf("unexpected routes: %+v", cfg.Routes)
	}
	if cfg.RatePerSecond != 5 || cfg.Burst != 40 || cfg.UpstreamTimeout != 2*time.Second {
		t.Fatalf("unexpected config: %+v", cfg)
	}
}

func TestLoadInvalid(t *testing.T) {
	t.Setenv("CATALOG_URL", "not a url")
	if _, err := Load(); err == nil {
		t.Fatal("expected error")
	}
	t.Setenv("CATALOG_URL", "")
	t.Setenv("RATE_LIMIT_BURST", "-1")
	if _, err := Load(); err == nil {
		t.Fatal("expected error for negative burst")
	}
}
