// Package httpapi exposes the HTTP API of the service: probes and a first versioned endpoint.
package httpapi

import (
	"encoding/json"
	"log/slog"
	"net/http"
	"sync/atomic"
)

// API serves the HTTP endpoints.
type API struct {
	service string
	logger  *slog.Logger
	ready   atomic.Bool
}

// New returns an API that reports ready until SetReady(false).
func New(service string, logger *slog.Logger) *API {
	a := &API{service: service, logger: logger}
	a.ready.Store(true)
	return a
}

// SetReady toggles the readiness probe (false during shutdown, to drain traffic first).
func (a *API) SetReady(ready bool) { a.ready.Store(ready) }

// Handler routes the requests.
func (a *API) Handler() http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("GET /healthz", func(w http.ResponseWriter, _ *http.Request) {
		writeJSON(w, http.StatusOK, map[string]string{"status": "ok"})
	})
	mux.HandleFunc("GET /readyz", func(w http.ResponseWriter, _ *http.Request) {
		if !a.ready.Load() {
			writeJSON(w, http.StatusServiceUnavailable, map[string]string{"status": "draining"})
			return
		}
		writeJSON(w, http.StatusOK, map[string]string{"status": "ready"})
	})
	mux.HandleFunc("GET /v1/info", func(w http.ResponseWriter, r *http.Request) {
		a.logger.InfoContext(r.Context(), "info requested")
		writeJSON(w, http.StatusOK, map[string]string{"service": a.service})
	})
	return mux
}

func writeJSON(w http.ResponseWriter, status int, body any) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(body)
}
