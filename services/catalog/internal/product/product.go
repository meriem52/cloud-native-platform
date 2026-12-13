// Package product contains the catalog domain model and its storage.
package product

import (
	"context"
	"errors"
	"fmt"
	"sort"
	"strings"
	"sync"
)

// ErrNotFound is returned when a product does not exist.
var ErrNotFound = errors.New("product not found")

// ErrConflict is returned when a product with the same SKU already exists.
var ErrConflict = errors.New("product already exists")

// Product is an item that can be ordered.
type Product struct {
	SKU        string `json:"sku"`
	Name       string `json:"name"`
	PriceCents int64  `json:"price_cents"`
	Currency   string `json:"currency"`
}

// Validate checks business invariants.
func (p Product) Validate() error {
	var errs []string
	if strings.TrimSpace(p.SKU) == "" {
		errs = append(errs, "sku is required")
	}
	if strings.TrimSpace(p.Name) == "" {
		errs = append(errs, "name is required")
	}
	if p.PriceCents <= 0 {
		errs = append(errs, "price_cents must be positive")
	}
	if len(p.Currency) != 3 {
		errs = append(errs, "currency must be an ISO 4217 code")
	}
	if len(errs) > 0 {
		return fmt.Errorf("invalid product: %s", strings.Join(errs, "; "))
	}
	return nil
}

// Repository abstracts product storage.
type Repository interface {
	List(ctx context.Context) ([]Product, error)
	Get(ctx context.Context, sku string) (Product, error)
	Create(ctx context.Context, p Product) error
}

// MemoryRepository is a thread-safe in-memory Repository.
type MemoryRepository struct {
	mu    sync.RWMutex
	items map[string]Product
}

// NewMemoryRepository returns a repository seeded with the given products.
func NewMemoryRepository(seed ...Product) *MemoryRepository {
	r := &MemoryRepository{items: make(map[string]Product, len(seed))}
	for _, p := range seed {
		r.items[p.SKU] = p
	}
	return r
}

// List returns all products sorted by SKU.
func (r *MemoryRepository) List(_ context.Context) ([]Product, error) {
	r.mu.RLock()
	defer r.mu.RUnlock()
	out := make([]Product, 0, len(r.items))
	for _, p := range r.items {
		out = append(out, p)
	}
	sort.Slice(out, func(i, j int) bool { return out[i].SKU < out[j].SKU })
	return out, nil
}

// Get returns a product by SKU.
func (r *MemoryRepository) Get(_ context.Context, sku string) (Product, error) {
	r.mu.RLock()
	defer r.mu.RUnlock()
	p, ok := r.items[sku]
	if !ok {
		return Product{}, ErrNotFound
	}
	return p, nil
}

// Create stores a new product.
func (r *MemoryRepository) Create(_ context.Context, p Product) error {
	r.mu.Lock()
	defer r.mu.Unlock()
	if _, ok := r.items[p.SKU]; ok {
		return ErrConflict
	}
	r.items[p.SKU] = p
	return nil
}

// DemoProducts is the seed data used in local and demo environments.
func DemoProducts() []Product {
	return []Product{
		{SKU: "SKU-1001", Name: "Mechanical keyboard", PriceCents: 8900, Currency: "EUR"},
		{SKU: "SKU-1002", Name: "27\" 4K monitor", PriceCents: 32900, Currency: "EUR"},
		{SKU: "SKU-1003", Name: "USB-C dock", PriceCents: 12900, Currency: "EUR"},
	}
}
