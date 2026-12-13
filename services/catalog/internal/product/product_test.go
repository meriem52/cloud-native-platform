package product

import (
	"context"
	"errors"
	"testing"
)

func TestValidate(t *testing.T) {
	tests := []struct {
		name    string
		p       Product
		wantErr bool
	}{
		{"valid", Product{SKU: "A", Name: "a", PriceCents: 1, Currency: "EUR"}, false},
		{"missing sku", Product{Name: "a", PriceCents: 1, Currency: "EUR"}, true},
		{"blank name", Product{SKU: "A", Name: " ", PriceCents: 1, Currency: "EUR"}, true},
		{"zero price", Product{SKU: "A", Name: "a", Currency: "EUR"}, true},
		{"bad currency", Product{SKU: "A", Name: "a", PriceCents: 1, Currency: "EURO"}, true},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			if err := tt.p.Validate(); (err != nil) != tt.wantErr {
				t.Fatalf("Validate() error = %v, wantErr %v", err, tt.wantErr)
			}
		})
	}
}

func TestMemoryRepository(t *testing.T) {
	ctx := context.Background()
	repo := NewMemoryRepository(DemoProducts()...)

	list, _ := repo.List(ctx)
	if len(list) != 3 || list[0].SKU != "SKU-1001" {
		t.Fatalf("unexpected list: %+v", list)
	}
	if _, err := repo.Get(ctx, "nope"); !errors.Is(err, ErrNotFound) {
		t.Fatalf("expected ErrNotFound, got %v", err)
	}
	p := Product{SKU: "SKU-2000", Name: "Mouse", PriceCents: 2500, Currency: "EUR"}
	if err := repo.Create(ctx, p); err != nil {
		t.Fatalf("create: %v", err)
	}
	if err := repo.Create(ctx, p); !errors.Is(err, ErrConflict) {
		t.Fatalf("expected ErrConflict, got %v", err)
	}
	got, err := repo.Get(ctx, "SKU-2000")
	if err != nil || got != p {
		t.Fatalf("get after create: %+v, %v", got, err)
	}
}
