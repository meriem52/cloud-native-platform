// Package postgres implements order.Repository on PostgreSQL with pgx.
package postgres

import (
	"context"
	"embed"
	"encoding/json"
	"errors"
	"fmt"

	"github.com/golang-migrate/migrate/v4"
	_ "github.com/golang-migrate/migrate/v4/database/pgx/v5" // registers the pgx5:// driver
	"github.com/golang-migrate/migrate/v4/source/iofs"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"

	"github.com/meriem52/cloud-native-platform/services/orders/internal/events"
	"github.com/meriem52/cloud-native-platform/services/orders/internal/order"
)

//go:embed migrations/*.sql
var migrationsFS embed.FS

// Migrate applies all pending schema migrations. It is idempotent.
func Migrate(databaseURL string) error {
	src, err := iofs.New(migrationsFS, "migrations")
	if err != nil {
		return fmt.Errorf("load migrations: %w", err)
	}
	m, err := migrate.NewWithSourceInstance("iofs", src, migrateURL(databaseURL))
	if err != nil {
		return fmt.Errorf("init migrations: %w", err)
	}
	defer m.Close()
	if err := m.Up(); err != nil && !errors.Is(err, migrate.ErrNoChange) {
		return fmt.Errorf("apply migrations: %w", err)
	}
	return nil
}

// migrateURL converts a postgres:// URL to the scheme expected by the pgx v5 migrate driver.
func migrateURL(u string) string {
	for _, prefix := range []string{"postgres://", "postgresql://"} {
		if len(u) >= len(prefix) && u[:len(prefix)] == prefix {
			return "pgx5://" + u[len(prefix):]
		}
	}
	return u
}

// Repository stores orders in PostgreSQL.
type Repository struct {
	pool *pgxpool.Pool
}

// New returns a Repository backed by the given pool.
func New(pool *pgxpool.Pool) *Repository { return &Repository{pool: pool} }

// Ping checks database connectivity (used by the readiness probe).
func (r *Repository) Ping(ctx context.Context) error { return r.pool.Ping(ctx) }

// Create inserts the order and its lines in a single transaction.
func (r *Repository) Create(ctx context.Context, o order.Order) error {
	return pgx.BeginFunc(ctx, r.pool, func(tx pgx.Tx) error {
		_, err := tx.Exec(ctx,
			`INSERT INTO orders (id, customer_id, currency, total_cents, status, created_at)
			 VALUES ($1, $2, $3, $4, $5, $6)`,
			o.ID, o.CustomerID, o.Currency, o.TotalCents, string(o.Status), o.CreatedAt)
		if err != nil {
			return fmt.Errorf("insert order: %w", err)
		}
		rows := make([][]any, len(o.Items))
		for i, it := range o.Items {
			rows[i] = []any{o.ID, i, it.SKU, it.Quantity, it.UnitPriceCents}
		}
		_, err = tx.CopyFrom(ctx, pgx.Identifier{"order_items"},
			[]string{"order_id", "line_no", "sku", "quantity", "unit_price_cents"},
			pgx.CopyFromRows(rows))
		if err != nil {
			return fmt.Errorf("insert order items: %w", err)
		}
		payload, err := json.Marshal(events.NewOrderCreated(o))
		if err != nil {
			return fmt.Errorf("encode OrderCreated: %w", err)
		}
		// The request's trace context travels with the event: the relay publishes it in the same trace.
		traceContext, err := json.Marshal(events.TraceCarrier(ctx))
		if err != nil {
			return fmt.Errorf("encode trace context: %w", err)
		}
		_, err = tx.Exec(ctx,
			`INSERT INTO outbox (aggregate_id, subject, msg_id, payload, trace_context) VALUES ($1, $2, $3, $4, $5)`,
			o.ID, events.SubjectOrderCreated, o.ID, payload, traceContext)
		if err != nil {
			return fmt.Errorf("insert outbox event: %w", err)
		}
		return nil
	})
}

// UpdateStatus applies a status transition atomically (row lock).
func (r *Repository) UpdateStatus(ctx context.Context, id string, status order.Status) error {
	return pgx.BeginFunc(ctx, r.pool, func(tx pgx.Tx) error {
		var current string
		err := tx.QueryRow(ctx, `SELECT status FROM orders WHERE id::text = $1 FOR UPDATE`, id).Scan(&current)
		if errors.Is(err, pgx.ErrNoRows) {
			return order.ErrNotFound
		}
		if err != nil {
			return fmt.Errorf("lock order: %w", err)
		}
		if !order.CanTransition(order.Status(current), status) {
			return fmt.Errorf("%w: %s -> %s", order.ErrInvalidTransition, current, status)
		}
		if _, err := tx.Exec(ctx, `UPDATE orders SET status = $2 WHERE id::text = $1`, id, string(status)); err != nil {
			return fmt.Errorf("update status: %w", err)
		}
		return nil
	})
}

const selectOrders = `
SELECT o.id::text, o.customer_id, o.currency, o.total_cents, o.status, o.created_at,
       COALESCE(json_agg(json_build_object(
           'sku', i.sku, 'quantity', i.quantity, 'unit_price_cents', i.unit_price_cents
       ) ORDER BY i.line_no) FILTER (WHERE i.order_id IS NOT NULL), '[]')
FROM orders o
LEFT JOIN order_items i ON i.order_id = o.id
`

// Get returns an order by ID, or order.ErrNotFound.
func (r *Repository) Get(ctx context.Context, id string) (order.Order, error) {
	rows, err := r.pool.Query(ctx, selectOrders+`WHERE o.id::text = $1 GROUP BY o.id`, id)
	if err != nil {
		return order.Order{}, fmt.Errorf("query order: %w", err)
	}
	orders, err := scanOrders(rows)
	if err != nil {
		return order.Order{}, err
	}
	if len(orders) == 0 {
		return order.Order{}, order.ErrNotFound
	}
	return orders[0], nil
}

// ListByCustomer returns a customer's orders, newest first.
func (r *Repository) ListByCustomer(ctx context.Context, customerID string) ([]order.Order, error) {
	rows, err := r.pool.Query(ctx,
		selectOrders+`WHERE o.customer_id = $1 GROUP BY o.id ORDER BY o.created_at DESC LIMIT 100`, customerID)
	if err != nil {
		return nil, fmt.Errorf("query orders: %w", err)
	}
	return scanOrders(rows)
}

func scanOrders(rows pgx.Rows) ([]order.Order, error) {
	defer rows.Close()
	out := []order.Order{}
	for rows.Next() {
		var (
			o      order.Order
			status string
			items  []byte
		)
		if err := rows.Scan(&o.ID, &o.CustomerID, &o.Currency, &o.TotalCents, &status, &o.CreatedAt, &items); err != nil {
			return nil, fmt.Errorf("scan order: %w", err)
		}
		if err := json.Unmarshal(items, &o.Items); err != nil {
			return nil, fmt.Errorf("decode order items: %w", err)
		}
		o.Status = order.Status(status)
		o.CreatedAt = o.CreatedAt.UTC()
		out = append(out, o)
	}
	return out, rows.Err()
}
