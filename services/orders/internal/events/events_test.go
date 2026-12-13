package events

import (
	"encoding/json"
	"testing"
	"time"

	"github.com/meriem52/cloud-native-platform/services/orders/internal/order"
)

func TestNewOrderCreated(t *testing.T) {
	o := order.NewOrder(order.CreateRequest{CustomerID: "c1", Currency: "EUR", Items: []order.Item{
		{SKU: "SKU-1001", Quantity: 2, UnitPriceCents: 8900},
	}}, time.Date(2026, 12, 13, 12, 0, 0, 0, time.UTC))

	ev := NewOrderCreated(o)
	if ev.ID != o.ID || ev.Type != TypeOrderCreated || ev.Data.TotalCents != 17800 || len(ev.Data.Items) != 1 {
		t.Fatalf("unexpected envelope: %+v", ev)
	}

	raw, _ := json.Marshal(ev)
	var decoded map[string]any
	_ = json.Unmarshal(raw, &decoded)
	for _, key := range []string{"id", "type", "source", "time", "specversion", "data"} {
		if _, ok := decoded[key]; !ok {
			t.Errorf("missing envelope field %q in %s", key, raw)
		}
	}
	line := decoded["data"].(map[string]any)["items"].([]any)[0].(map[string]any)
	if _, leaked := line["unit_price_cents"]; leaked {
		t.Errorf("price must not be part of the reservation line: %v", line)
	}
}
