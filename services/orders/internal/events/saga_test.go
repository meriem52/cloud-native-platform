package events

import (
	"context"
	"errors"
	"testing"
	"time"

	"github.com/meriem52/cloud-native-platform/services/orders/internal/order"
)

func TestHandleInventoryResult(t *testing.T) {
	ctx := context.Background()
	repo := order.NewMemoryRepository()
	o := order.NewOrder(order.CreateRequest{CustomerID: "c", Currency: "EUR", Items: []order.Item{{SKU: "A", Quantity: 1, UnitPriceCents: 1}}}, time.Now())
	_ = repo.Create(ctx, o)
	payload := []byte(`{"order_id":"` + o.ID + `"}`)

	tests := []struct {
		name    string
		subject string
		data    []byte
		want    Action
	}{
		{"reserved confirms", SubjectInventoryReserved, payload, Ack},
		{"redelivery is idempotent", SubjectInventoryReserved, payload, Ack},
		{"conflicting result is dropped", SubjectInventoryRejected, payload, Term},
		{"unknown order", SubjectInventoryReserved, []byte(`{"order_id":"nope"}`), Term},
		{"invalid json", SubjectInventoryReserved, []byte(`{`), Term},
		{"unexpected subject", "orders.other", payload, Term},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			if got, _ := HandleInventoryResult(ctx, repo, tt.subject, tt.data); got != tt.want {
				t.Fatalf("action = %v, want %v", got, tt.want)
			}
		})
	}
	got, _ := repo.Get(ctx, o.ID)
	if got.Status != order.StatusConfirmed {
		t.Fatalf("status = %s, want CONFIRMED", got.Status)
	}
}

type failingUpdater struct{}

func (failingUpdater) UpdateStatus(context.Context, string, order.Status) error {
	return errors.New("database unavailable")
}

func TestTransientErrorIsRetried(t *testing.T) {
	got, err := HandleInventoryResult(context.Background(), failingUpdater{}, SubjectInventoryRejected, []byte(`{"order_id":"x"}`))
	if got != Nak || err == nil {
		t.Fatalf("got %v %v, want Nak", got, err)
	}
}
