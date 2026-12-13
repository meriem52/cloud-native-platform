// Package proxy routes public API paths to internal services.
package proxy

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"errors"
	"log/slog"
	"net/http"
	"net/http/httputil"
	"strings"
	"time"

	"github.com/meriem52/cloud-native-platform/services/gateway/internal/config"
)

// RequestIDHeader is propagated to every upstream and returned to the client.
const RequestIDHeader = "X-Request-ID"

const maxBodyBytes = 1 << 20

// New builds the gateway handler: request ID, body limit, timeout and prefix routing.
func New(routes []config.Route, timeout time.Duration, transport http.RoundTripper, logger *slog.Logger) http.Handler {
	mux := http.NewServeMux()
	// The gateway is stateless: ready as soon as it serves. Upstream health is
	// reported by each service's own probes, so it is not cascaded here.
	health := func(w http.ResponseWriter, _ *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		_, _ = w.Write([]byte(`{"status":"ok"}`))
	}
	mux.HandleFunc("GET /healthz", health)
	mux.HandleFunc("GET /readyz", health)
	for _, rt := range routes {
		mux.Handle(rt.Prefix, newReverseProxy(rt, timeout, transport, logger))
	}
	return withRequestID(limitBody(mux))
}

func newReverseProxy(rt config.Route, timeout time.Duration, transport http.RoundTripper, logger *slog.Logger) http.Handler {
	upstream := rt.Upstream
	rp := &httputil.ReverseProxy{
		Rewrite: func(pr *httputil.ProxyRequest) {
			pr.SetURL(upstream)
			// /api/orders/v1/orders -> /v1/orders on the orders service.
			pr.Out.URL.Path = "/" + strings.TrimPrefix(pr.In.URL.Path, rt.Prefix)
			pr.Out.URL.RawPath = ""
			pr.SetXForwarded()
			pr.Out.Header.Set(RequestIDHeader, pr.In.Header.Get(RequestIDHeader))
		},
		Transport: transport,
		ErrorHandler: func(w http.ResponseWriter, r *http.Request, err error) {
			status := http.StatusBadGateway
			if errors.Is(err, context.DeadlineExceeded) {
				status = http.StatusGatewayTimeout
			}
			logger.WarnContext(r.Context(), "upstream error",
				"upstream", upstream.Host, "path", r.URL.Path, "status", status, "error", err,
				"request_id", r.Header.Get(RequestIDHeader))
			w.Header().Set("Content-Type", "application/json")
			w.WriteHeader(status)
			_, _ = w.Write([]byte(`{"error":"upstream unavailable"}`))
		},
	}
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		ctx, cancel := context.WithTimeout(r.Context(), timeout)
		defer cancel()
		rp.ServeHTTP(w, r.WithContext(ctx))
	})
}

func withRequestID(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		id := r.Header.Get(RequestIDHeader)
		if !validRequestID(id) {
			id = newRequestID()
			r.Header.Set(RequestIDHeader, id)
		}
		w.Header().Set(RequestIDHeader, id)
		next.ServeHTTP(w, r)
	})
}

// validRequestID accepts short, printable IDs only, to avoid log injection.
func validRequestID(id string) bool {
	if id == "" || len(id) > 128 {
		return false
	}
	for _, c := range id {
		if c < 0x21 || c > 0x7e {
			return false
		}
	}
	return true
}

func newRequestID() string {
	var b [16]byte
	_, _ = rand.Read(b[:])
	return hex.EncodeToString(b[:])
}

func limitBody(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		r.Body = http.MaxBytesReader(w, r.Body, maxBodyBytes)
		next.ServeHTTP(w, r)
	})
}
