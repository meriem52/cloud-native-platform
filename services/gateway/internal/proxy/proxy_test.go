package proxy

import (
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"net/url"
	"strings"
	"testing"
	"time"

	"github.com/meriem52/cloud-native-platform/services/gateway/internal/config"
)

func upstream(t *testing.T, name string, delay time.Duration) *url.URL {
	t.Helper()
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if delay > 0 {
			select {
			case <-time.After(delay):
			case <-r.Context().Done():
				return
			}
		}
		w.Header().Set("X-Seen-Request-ID", r.Header.Get(RequestIDHeader))
		w.Header().Set("X-Seen-Forwarded-Host", r.Header.Get("X-Forwarded-Host"))
		_, _ = io.WriteString(w, name+" "+r.Method+" "+r.URL.RequestURI())
	}))
	t.Cleanup(srv.Close)
	u, _ := url.Parse(srv.URL)
	return u
}

func gateway(t *testing.T, timeout time.Duration) *httptest.Server {
	t.Helper()
	routes := []config.Route{
		{Prefix: "/api/catalog/", Upstream: upstream(t, "catalog", 0)},
		{Prefix: "/api/orders/", Upstream: upstream(t, "orders", 0)},
		{Prefix: "/api/slow/", Upstream: upstream(t, "slow", time.Second)},
		{Prefix: "/api/down/", Upstream: &url.URL{Scheme: "http", Host: "127.0.0.1:1"}},
	}
	gw := httptest.NewServer(New(routes, timeout, http.DefaultTransport, slog.New(slog.NewTextHandler(io.Discard, nil))))
	t.Cleanup(gw.Close)
	return gw
}

func TestRouting(t *testing.T) {
	gw := gateway(t, 2*time.Second)
	tests := []struct {
		method, path string
		wantStatus   int
		wantBody     string
	}{
		{http.MethodGet, "/api/catalog/v1/products?limit=2", 200, "catalog GET /v1/products?limit=2"},
		{http.MethodPost, "/api/orders/v1/orders", 200, "orders POST /v1/orders"},
		{http.MethodGet, "/api/unknown/x", 404, ""},
		{http.MethodGet, "/api/down/x", 502, "upstream unavailable"},
		{http.MethodGet, "/healthz", 200, `"ok"`},
		{http.MethodGet, "/readyz", 200, `"ok"`},
	}
	for _, tt := range tests {
		t.Run(tt.method+" "+tt.path, func(t *testing.T) {
			req, _ := http.NewRequest(tt.method, gw.URL+tt.path, strings.NewReader("{}"))
			resp, err := http.DefaultClient.Do(req)
			if err != nil {
				t.Fatal(err)
			}
			defer resp.Body.Close()
			body, _ := io.ReadAll(resp.Body)
			if resp.StatusCode != tt.wantStatus || !strings.Contains(string(body), tt.wantBody) {
				t.Fatalf("got %d %q, want %d containing %q", resp.StatusCode, body, tt.wantStatus, tt.wantBody)
			}
			if resp.Header.Get(RequestIDHeader) == "" {
				t.Fatal("response must carry a request ID")
			}
		})
	}
}

func TestRequestIDPropagation(t *testing.T) {
	gw := gateway(t, 2*time.Second)
	for _, tc := range []struct{ sent, wantSame bool }{{true, true}, {false, false}} {
		req, _ := http.NewRequest(http.MethodGet, gw.URL+"/api/catalog/v1/products", nil)
		if tc.sent {
			req.Header.Set(RequestIDHeader, "abc-123")
		}
		resp, err := http.DefaultClient.Do(req)
		if err != nil {
			t.Fatal(err)
		}
		resp.Body.Close()
		seen := resp.Header.Get("X-Seen-Request-ID")
		if seen == "" || seen != resp.Header.Get(RequestIDHeader) {
			t.Fatalf("upstream saw %q, client got %q", seen, resp.Header.Get(RequestIDHeader))
		}
		if tc.wantSame && seen != "abc-123" {
			t.Fatalf("incoming request ID not preserved: %q", seen)
		}
		if resp.Header.Get("X-Seen-Forwarded-Host") == "" {
			t.Fatal("X-Forwarded-Host not set")
		}
	}
}

func TestUpstreamTimeout(t *testing.T) {
	gw := gateway(t, 100*time.Millisecond)
	resp, err := http.Get(gw.URL + "/api/slow/x")
	if err != nil {
		t.Fatal(err)
	}
	resp.Body.Close()
	if resp.StatusCode != http.StatusGatewayTimeout {
		t.Fatalf("status = %d, want 504", resp.StatusCode)
	}
}

func TestValidRequestID(t *testing.T) {
	for id, want := range map[string]bool{"abc-123": true, "": false, "a b": false, "x\ny": false, strings.Repeat("a", 129): false} {
		if got := validRequestID(id); got != want {
			t.Errorf("validRequestID(%q) = %v, want %v", id, got, want)
		}
	}
}
