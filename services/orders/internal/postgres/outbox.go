package postgres

import (
	"context"
	"fmt"
	"log/slog"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"

	"github.com/meriem52/cloud-native-platform/services/orders/internal/events"
)

// RawPublisher publishes an already-encoded event with a de-duplication ID.
type RawPublisher interface {
	PublishRaw(ctx context.Context, subject, msgID string, payload []byte) error
}

// Relay moves events from the outbox table to the message broker.
//
// Rows are claimed with FOR UPDATE SKIP LOCKED so that several replicas can relay in
// parallel without publishing the same row twice concurrently. Publication is at-least-once:
// a crash between publish and commit republishes the row, which JetStream de-duplicates
// thanks to the stable msg_id.
type Relay struct {
	pool      *pgxpool.Pool
	publisher RawPublisher
	logger    *slog.Logger
	batchSize int
	interval  time.Duration
}

// NewRelay builds a Relay.
func NewRelay(pool *pgxpool.Pool, publisher RawPublisher, logger *slog.Logger) *Relay {
	return &Relay{pool: pool, publisher: publisher, logger: logger, batchSize: 100, interval: 500 * time.Millisecond}
}

// RunOnce relays one batch and returns the number of published events.
func (r *Relay) RunOnce(ctx context.Context) (int, error) {
	published := 0
	err := pgx.BeginFunc(ctx, r.pool, func(tx pgx.Tx) error {
		rows, err := tx.Query(ctx, `
			SELECT id, subject, msg_id, payload, trace_context FROM outbox
			WHERE published_at IS NULL
			ORDER BY id
			LIMIT $1
			FOR UPDATE SKIP LOCKED`, r.batchSize)
		if err != nil {
			return fmt.Errorf("claim outbox rows: %w", err)
		}
		type row struct {
			id             int64
			subject, msgID string
			payload        []byte
			traceContext   map[string]string
		}
		var batch []row
		for rows.Next() {
			var rw row
			if err := rows.Scan(&rw.id, &rw.subject, &rw.msgID, &rw.payload, &rw.traceContext); err != nil {
				rows.Close()
				return fmt.Errorf("scan outbox row: %w", err)
			}
			batch = append(batch, rw)
		}
		rows.Close()
		if err := rows.Err(); err != nil {
			return err
		}
		for _, rw := range batch {
			if err := r.publisher.PublishRaw(events.ContextFromCarrier(ctx, rw.traceContext), rw.subject, rw.msgID, rw.payload); err != nil {
				// Keep order: stop at the first failure, retry this row on the next tick.
				_, _ = tx.Exec(ctx, `UPDATE outbox SET attempts = attempts + 1 WHERE id = $1`, rw.id)
				r.logger.WarnContext(ctx, "outbox publish failed", "outbox_id", rw.id, "subject", rw.subject, "error", err)
				return nil
			}
			if _, err := tx.Exec(ctx, `UPDATE outbox SET published_at = now(), attempts = attempts + 1 WHERE id = $1`, rw.id); err != nil {
				return fmt.Errorf("mark outbox row %d published: %w", rw.id, err)
			}
			published++
		}
		return nil
	})
	return published, err
}

// Pending returns the number of events waiting to be relayed (exposed as a metric later).
func (r *Relay) Pending(ctx context.Context) (int64, error) {
	var n int64
	err := r.pool.QueryRow(ctx, `SELECT count(*) FROM outbox WHERE published_at IS NULL`).Scan(&n)
	return n, err
}

// Run relays continuously until ctx is cancelled.
func (r *Relay) Run(ctx context.Context) {
	t := time.NewTicker(r.interval)
	defer t.Stop()
	for {
		n, err := r.RunOnce(ctx)
		if err != nil && ctx.Err() == nil {
			r.logger.ErrorContext(ctx, "outbox relay error", "error", err)
		}
		if n == r.batchSize {
			continue // backlog: drain without waiting
		}
		select {
		case <-ctx.Done():
			return
		case <-t.C:
		}
	}
}
