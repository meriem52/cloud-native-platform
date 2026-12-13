// Package order contains the order domain model, validation and storage.
package order

import (
	"context"
	"crypto/rand"
	"errors"
	"fmt"
	"sort"
	"strings"
	"sync"
	"time"
)

// Status is the lifecycle state of an order.
type Status string

// Order statuses.
const (
	StatusPending   Status = "PENDING"
	StatusConfirmed Status = "CONFIRMED"
	StatusRejected  Status = "REJECTED"
)

const maxItems = 50

// ErrNotFound is returned when an order does not exist.
var ErrNotFound = errors.New("order not found")

// ErrInvalidTransition is returned when a status change is not allowed.
var ErrInvalidTransition = errors.New("invalid status transition")

// CanTransition reports whether an order may move from one status to another.
// Re-applying the current status is allowed so that redelivered events are idempotent.
func CanTransition(from, to Status) bool {
	if from == to {
		return true
	}
	return from == StatusPending && (to == StatusConfirmed || to == StatusRejected)
}

// Item is a line of an order.
type Item struct {
	SKU            string `json:"sku"`
	Quantity       int    `json:"quantity"`
	UnitPriceCents int64  `json:"unit_price_cents"`
}

// CreateRequest is the input to create an order.
type CreateRequest struct {
	CustomerID string `json:"customer_id"`
	Currency   string `json:"currency"`
	Items      []Item `json:"items"`
}

// Order is a customer order.
type Order struct {
	ID         string    `json:"id"`
	CustomerID string    `json:"customer_id"`
	Currency   string    `json:"currency"`
	Items      []Item    `json:"items"`
	TotalCents int64     `json:"total_cents"`
	Status     Status    `json:"status"`
	CreatedAt  time.Time `json:"created_at"`
}

// ValidationError lists every invalid field of a request.
type ValidationError struct{ Problems []string }

func (e *ValidationError) Error() string {
	return "invalid order: " + strings.Join(e.Problems, "; ")
}

// Validate checks the request and returns a *ValidationError when invalid.
func (r CreateRequest) Validate() error {
	var p []string
	if strings.TrimSpace(r.CustomerID) == "" {
		p = append(p, "customer_id is required")
	}
	if len(r.Currency) != 3 {
		p = append(p, "currency must be an ISO 4217 code")
	}
	switch {
	case len(r.Items) == 0:
		p = append(p, "at least one item is required")
	case len(r.Items) > maxItems:
		// Do not validate each line of an oversized payload.
		return &ValidationError{Problems: append(p, fmt.Sprintf("at most %d items are allowed", maxItems))}
	}
	seen := make(map[string]bool, len(r.Items))
	for i, it := range r.Items {
		if strings.TrimSpace(it.SKU) == "" {
			p = append(p, fmt.Sprintf("items[%d].sku is required", i))
		} else if seen[it.SKU] {
			p = append(p, fmt.Sprintf("items[%d].sku %q is duplicated", i, it.SKU))
		}
		seen[it.SKU] = true
		if it.Quantity < 1 || it.Quantity > 1000 {
			p = append(p, fmt.Sprintf("items[%d].quantity must be between 1 and 1000", i))
		}
		if it.UnitPriceCents <= 0 {
			p = append(p, fmt.Sprintf("items[%d].unit_price_cents must be positive", i))
		}
	}
	if len(p) > 0 {
		return &ValidationError{Problems: p}
	}
	return nil
}

// Total returns the order amount in cents.
func Total(items []Item) int64 {
	var t int64
	for _, it := range items {
		t += int64(it.Quantity) * it.UnitPriceCents
	}
	return t
}

// NewOrder builds a pending order from a validated request.
func NewOrder(req CreateRequest, now time.Time) Order {
	items := make([]Item, len(req.Items))
	copy(items, req.Items)
	return Order{
		ID:         NewID(),
		CustomerID: req.CustomerID,
		Currency:   strings.ToUpper(req.Currency),
		Items:      items,
		TotalCents: Total(items),
		Status:     StatusPending,
		CreatedAt:  now.UTC().Truncate(time.Microsecond), // PostgreSQL precision
	}
}

// NewID returns a random RFC 4122 version 4 UUID.
func NewID() string {
	var b [16]byte
	_, _ = rand.Read(b[:])
	b[6] = (b[6] & 0x0f) | 0x40
	b[8] = (b[8] & 0x3f) | 0x80
	return fmt.Sprintf("%x-%x-%x-%x-%x", b[0:4], b[4:6], b[6:8], b[8:10], b[10:16])
}

// Repository abstracts order storage.
type Repository interface {
	Create(ctx context.Context, o Order) error
	Get(ctx context.Context, id string) (Order, error)
	ListByCustomer(ctx context.Context, customerID string) ([]Order, error)
	UpdateStatus(ctx context.Context, id string, status Status) error
}

// MemoryRepository is a thread-safe in-memory Repository.
type MemoryRepository struct {
	mu     sync.RWMutex
	orders map[string]Order
}

// NewMemoryRepository returns an empty in-memory repository.
func NewMemoryRepository() *MemoryRepository {
	return &MemoryRepository{orders: make(map[string]Order)}
}

// Create stores an order.
func (r *MemoryRepository) Create(_ context.Context, o Order) error {
	r.mu.Lock()
	defer r.mu.Unlock()
	r.orders[o.ID] = o
	return nil
}

// Get returns an order by ID.
func (r *MemoryRepository) Get(_ context.Context, id string) (Order, error) {
	r.mu.RLock()
	defer r.mu.RUnlock()
	o, ok := r.orders[id]
	if !ok {
		return Order{}, ErrNotFound
	}
	return o, nil
}

// ListByCustomer returns a customer's orders, newest first.
func (r *MemoryRepository) ListByCustomer(_ context.Context, customerID string) ([]Order, error) {
	r.mu.RLock()
	defer r.mu.RUnlock()
	out := []Order{}
	for _, o := range r.orders {
		if o.CustomerID == customerID {
			out = append(out, o)
		}
	}
	sort.Slice(out, func(i, j int) bool { return out[i].CreatedAt.After(out[j].CreatedAt) })
	return out, nil
}

// UpdateStatus applies a status transition.
func (r *MemoryRepository) UpdateStatus(_ context.Context, id string, status Status) error {
	r.mu.Lock()
	defer r.mu.Unlock()
	o, ok := r.orders[id]
	if !ok {
		return ErrNotFound
	}
	if !CanTransition(o.Status, status) {
		return fmt.Errorf("%w: %s -> %s", ErrInvalidTransition, o.Status, status)
	}
	o.Status = status
	r.orders[id] = o
	return nil
}
