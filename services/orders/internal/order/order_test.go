package order

import (
	"context"
	"errors"
	"regexp"
	"testing"
	"time"
)

func validRequest() CreateRequest {
	return CreateRequest{
		CustomerID: "cust-1",
		Currency:   "eur",
		Items: []Item{
			{SKU: "SKU-1001", Quantity: 2, UnitPriceCents: 8900},
			{SKU: "SKU-1003", Quantity: 1, UnitPriceCents: 12900},
		},
	}
}

func TestValidate(t *testing.T) {
	tests := []struct {
		name   string
		mutate func(*CreateRequest)
		want   int // number of problems
	}{
		{"valid", func(*CreateRequest) {}, 0},
		{"no customer", func(r *CreateRequest) { r.CustomerID = "" }, 1},
		{"bad currency", func(r *CreateRequest) { r.Currency = "E" }, 1},
		{"no items", func(r *CreateRequest) { r.Items = nil }, 1},
		{"duplicate sku", func(r *CreateRequest) { r.Items[1].SKU = "SKU-1001" }, 1},
		{"bad quantity and price", func(r *CreateRequest) { r.Items[0].Quantity = 0; r.Items[0].UnitPriceCents = -1 }, 2},
		{"too many items", func(r *CreateRequest) { r.Items = make([]Item, maxItems+1) }, 1},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			req := validRequest()
			tt.mutate(&req)
			err := req.Validate()
			if tt.want == 0 {
				if err != nil {
					t.Fatalf("unexpected error: %v", err)
				}
				return
			}
			var ve *ValidationError
			if !errors.As(err, &ve) {
				t.Fatalf("expected ValidationError, got %v", err)
			}
			if len(ve.Problems) != tt.want {
				t.Fatalf("got %d problems (%v), want %d", len(ve.Problems), ve.Problems, tt.want)
			}
		})
	}
}

func TestNewOrder(t *testing.T) {
	now := time.Date(2026, 12, 13, 10, 0, 0, 0, time.FixedZone("CET", 3600))
	o := NewOrder(validRequest(), now)
	if o.TotalCents != 2*8900+12900 {
		t.Fatalf("total = %d", o.TotalCents)
	}
	if o.Status != StatusPending || o.Currency != "EUR" || !o.CreatedAt.Equal(now) || o.CreatedAt.Location() != time.UTC {
		t.Fatalf("unexpected order: %+v", o)
	}
	if !regexp.MustCompile(`^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$`).MatchString(o.ID) {
		t.Fatalf("invalid uuid %q", o.ID)
	}
}

func TestMemoryRepository(t *testing.T) {
	ctx := context.Background()
	repo := NewMemoryRepository()
	base := time.Now()
	older := NewOrder(validRequest(), base.Add(-time.Hour))
	newer := NewOrder(validRequest(), base)
	other := NewOrder(CreateRequest{CustomerID: "cust-2", Currency: "EUR", Items: validRequest().Items}, base)
	for _, o := range []Order{older, newer, other} {
		if err := repo.Create(ctx, o); err != nil {
			t.Fatal(err)
		}
	}
	list, _ := repo.ListByCustomer(ctx, "cust-1")
	if len(list) != 2 || list[0].ID != newer.ID {
		t.Fatalf("unexpected list order: %+v", list)
	}
	if _, err := repo.Get(ctx, "missing"); !errors.Is(err, ErrNotFound) {
		t.Fatalf("expected ErrNotFound, got %v", err)
	}
}

func TestStatusTransitions(t *testing.T) {
	ctx := context.Background()
	repo := NewMemoryRepository()
	o := NewOrder(validRequest(), time.Now())
	_ = repo.Create(ctx, o)

	if err := repo.UpdateStatus(ctx, o.ID, StatusConfirmed); err != nil {
		t.Fatalf("pending -> confirmed: %v", err)
	}
	if err := repo.UpdateStatus(ctx, o.ID, StatusConfirmed); err != nil {
		t.Fatalf("idempotent re-apply: %v", err)
	}
	if err := repo.UpdateStatus(ctx, o.ID, StatusRejected); !errors.Is(err, ErrInvalidTransition) {
		t.Fatalf("confirmed -> rejected must fail, got %v", err)
	}
	if err := repo.UpdateStatus(ctx, "missing", StatusConfirmed); !errors.Is(err, ErrNotFound) {
		t.Fatalf("expected ErrNotFound, got %v", err)
	}
	got, _ := repo.Get(ctx, o.ID)
	if got.Status != StatusConfirmed {
		t.Fatalf("status = %s", got.Status)
	}
}
