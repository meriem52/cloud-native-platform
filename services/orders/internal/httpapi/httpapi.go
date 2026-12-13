// Package httpapi exposes the orders service over HTTP.
package httpapi

import (
	"context"
	"encoding/json"
	"errors"
	"log/slog"
	"net/http"
	"sync/atomic"
	"time"

	"github.com/meriem52/cloud-native-platform/services/orders/internal/events"
	"github.com/meriem52/cloud-native-platform/services/orders/internal/order"
)

const maxBodyBytes = 1 << 20

// Server wires HTTP handlers to the order repository.
type Server struct {
	repo      order.Repository
	publisher events.Publisher
	checks    map[string]Pinger
	logger    *slog.Logger
	now       func() time.Time
	ready     atomic.Bool
}

// Option customises a Server.
type Option func(*Server)

// WithPublisher sets the domain event publisher (default: no-op, events go through the outbox).
func WithPublisher(p events.Publisher) Option { return func(s *Server) { s.publisher = p } }

// WithReadinessCheck adds a dependency checked by /readyz.
func WithReadinessCheck(name string, p Pinger) Option {
	return func(s *Server) { s.checks[name] = p }
}

// New builds a Server in the ready state.
func New(repo order.Repository, logger *slog.Logger, opts ...Option) *Server {
	s := &Server{repo: repo, publisher: events.NoopPublisher{}, checks: map[string]Pinger{}, logger: logger, now: time.Now}
	if p, ok := repo.(Pinger); ok {
		s.checks["database"] = p
	}
	for _, opt := range opts {
		opt(s)
	}
	s.ready.Store(true)
	return s
}

// SetReady toggles the readiness probe (used during graceful shutdown).
func (s *Server) SetReady(v bool) { s.ready.Store(v) }

// Handler returns the HTTP handler with middleware applied.
func (s *Server) Handler() http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("GET /healthz", func(w http.ResponseWriter, _ *http.Request) {
		writeJSON(w, http.StatusOK, map[string]string{"status": "ok"})
	})
	mux.HandleFunc("GET /readyz", s.readyz)
	mux.HandleFunc("POST /v1/orders", s.createOrder)
	mux.HandleFunc("GET /v1/orders/{id}", s.getOrder)
	mux.HandleFunc("GET /v1/orders", s.listOrders)
	return s.logRequests(mux)
}

// Pinger is implemented by repositories that depend on an external backend.
type Pinger interface {
	Ping(ctx context.Context) error
}

func (s *Server) readyz(w http.ResponseWriter, r *http.Request) {
	if !s.ready.Load() {
		writeJSON(w, http.StatusServiceUnavailable, map[string]string{"status": "shutting down"})
		return
	}
	ctx, cancel := context.WithTimeout(r.Context(), 2*time.Second)
	defer cancel()
	for name, p := range s.checks {
		if err := p.Ping(ctx); err != nil {
			s.logger.WarnContext(r.Context(), "readiness check failed", "dependency", name, "error", err)
			writeJSON(w, http.StatusServiceUnavailable, map[string]string{"status": name + " unavailable"})
			return
		}
	}
	writeJSON(w, http.StatusOK, map[string]string{"status": "ready"})
}

func (s *Server) createOrder(w http.ResponseWriter, r *http.Request) {
	var req order.CreateRequest
	dec := json.NewDecoder(http.MaxBytesReader(w, r.Body, maxBodyBytes))
	dec.DisallowUnknownFields()
	if err := dec.Decode(&req); err != nil {
		writeJSON(w, http.StatusBadRequest, problem{Error: "invalid JSON body"})
		return
	}
	if err := req.Validate(); err != nil {
		var ve *order.ValidationError
		if errors.As(err, &ve) {
			writeJSON(w, http.StatusUnprocessableEntity, problem{Error: "validation failed", Details: ve.Problems})
			return
		}
		s.internalError(w, r, err)
		return
	}
	o := order.NewOrder(req, s.now())
	if err := s.repo.Create(r.Context(), o); err != nil {
		s.internalError(w, r, err)
		return
	}
	s.logger.InfoContext(r.Context(), "order created", "order_id", o.ID, "total_cents", o.TotalCents)
	// Direct publishing is only used without a database (in-memory mode); with PostgreSQL the
	// event is written to the outbox in the same transaction. A failure here must not fail
	// the request, the order being already stored.
	if err := s.publisher.PublishOrderCreated(r.Context(), o); err != nil {
		s.logger.ErrorContext(r.Context(), "publish OrderCreated failed", "order_id", o.ID, "error", err)
	}
	w.Header().Set("Location", "/v1/orders/"+o.ID)
	writeJSON(w, http.StatusCreated, o)
}

func (s *Server) getOrder(w http.ResponseWriter, r *http.Request) {
	o, err := s.repo.Get(r.Context(), r.PathValue("id"))
	switch {
	case errors.Is(err, order.ErrNotFound):
		writeJSON(w, http.StatusNotFound, problem{Error: err.Error()})
	case err != nil:
		s.internalError(w, r, err)
	default:
		writeJSON(w, http.StatusOK, o)
	}
}

func (s *Server) listOrders(w http.ResponseWriter, r *http.Request) {
	customerID := r.URL.Query().Get("customer_id")
	if customerID == "" {
		writeJSON(w, http.StatusBadRequest, problem{Error: "customer_id query parameter is required"})
		return
	}
	items, err := s.repo.ListByCustomer(r.Context(), customerID)
	if err != nil {
		s.internalError(w, r, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"items": items})
}

type problem struct {
	Error   string   `json:"error"`
	Details []string `json:"details,omitempty"`
}

func (s *Server) internalError(w http.ResponseWriter, r *http.Request, err error) {
	s.logger.ErrorContext(r.Context(), "request failed", "path", r.URL.Path, "error", err)
	writeJSON(w, http.StatusInternalServerError, problem{Error: "internal error"})
}

type statusRecorder struct {
	http.ResponseWriter
	status int
}

func (rec *statusRecorder) WriteHeader(code int) {
	rec.status = code
	rec.ResponseWriter.WriteHeader(code)
}

func (s *Server) logRequests(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		start := time.Now()
		rec := &statusRecorder{ResponseWriter: w, status: http.StatusOK}
		next.ServeHTTP(rec, r)
		s.logger.InfoContext(r.Context(), "http request",
			"method", r.Method, "path", r.URL.Path, "status", rec.status,
			"duration_ms", time.Since(start).Milliseconds(), "request_id", r.Header.Get("X-Request-ID"))
	})
}

func writeJSON(w http.ResponseWriter, status int, v any) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(v)
}
