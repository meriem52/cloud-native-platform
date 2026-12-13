//go:build integration

package postgres

import (
	"context"
	"errors"
	"testing"
	"time"

	"github.com/jackc/pgx/v5/pgxpool"
	"github.com/testcontainers/testcontainers-go"
	tcpostgres "github.com/testcontainers/testcontainers-go/modules/postgres"
	"github.com/testcontainers/testcontainers-go/wait"

	"github.com/meriem52/cloud-native-platform/services/orders/internal/order"
)

func startPostgres(t *testing.T) *pgxpool.Pool {
	t.Helper()
	ctx := context.Background()
	ctr, err := tcpostgres.Run(ctx, "postgres:17-alpine",
		tcpostgres.WithDatabase("orders"),
		tcpostgres.WithUsername("orders"),
		tcpostgres.WithPassword("orders"),
		testcontainers.WithWaitStrategy(
			wait.ForLog("database system is ready to accept connections").WithOccurrence(2).WithStartupTimeout(60*time.Second)),
	)
	if err != nil {
		t.Fatalf("start postgres: %v", err)
	}
	t.Cleanup(func() { _ = testcontainers.TerminateContainer(ctr) })

	dsn, err := ctr.ConnectionString(ctx, "sslmode=disable")
	if err != nil {
		t.Fatal(err)
	}
	if err := Migrate(dsn); err != nil {
		t.Fatalf("migrate: %v", err)
	}
	if err := Migrate(dsn); err != nil { // second run must be a no-op
		t.Fatalf("migrate (idempotent): %v", err)
	}
	pool, err := pgxpool.New(ctx, dsn)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(pool.Close)
	return pool
}

func TestRepositoryRoundTrip(t *testing.T) {
	ctx := context.Background()
	repo := New(startPostgres(t))
	if err := repo.Ping(ctx); err != nil {
		t.Fatalf("ping: %v", err)
	}

	req := order.CreateRequest{CustomerID: "cust-1", Currency: "EUR", Items: []order.Item{
		{SKU: "SKU-1002", Quantity: 1, UnitPriceCents: 32900},
		{SKU: "SKU-1001", Quantity: 2, UnitPriceCents: 8900},
	}}
	older := order.NewOrder(req, time.Now().Add(-time.Hour).Truncate(time.Microsecond))
	newer := order.NewOrder(req, time.Now().Truncate(time.Microsecond))
	for _, o := range []order.Order{older, newer} {
		if err := repo.Create(ctx, o); err != nil {
			t.Fatalf("create: %v", err)
		}
	}

	got, err := repo.Get(ctx, newer.ID)
	if err != nil {
		t.Fatalf("get: %v", err)
	}
	if got.TotalCents != newer.TotalCents || len(got.Items) != 2 || got.Items[0].SKU != "SKU-1002" || !got.CreatedAt.Equal(newer.CreatedAt) {
		t.Fatalf("round trip mismatch:\n got %+v\nwant %+v", got, newer)
	}

	list, err := repo.ListByCustomer(ctx, "cust-1")
	if err != nil || len(list) != 2 || list[0].ID != newer.ID {
		t.Fatalf("list: %v %+v", err, list)
	}
	if empty, _ := repo.ListByCustomer(ctx, "nobody"); len(empty) != 0 {
		t.Fatalf("expected empty list, got %+v", empty)
	}
	if _, err := repo.Get(ctx, order.NewID()); !errors.Is(err, order.ErrNotFound) {
		t.Fatalf("expected ErrNotFound, got %v", err)
	}
}

func TestCreateIsAtomic(t *testing.T) {
	ctx := context.Background()
	repo := New(startPostgres(t))
	// Duplicate SKU violates UNIQUE(order_id, sku): the whole order must be rolled back.
	o := order.NewOrder(order.CreateRequest{CustomerID: "c", Currency: "EUR", Items: []order.Item{
		{SKU: "A", Quantity: 1, UnitPriceCents: 100},
		{SKU: "A", Quantity: 1, UnitPriceCents: 100},
	}}, time.Now())
	if err := repo.Create(ctx, o); err == nil {
		t.Fatal("expected constraint violation")
	}
	if _, err := repo.Get(ctx, o.ID); !errors.Is(err, order.ErrNotFound) {
		t.Fatalf("order should have been rolled back, got %v", err)
	}
}
