package httpapi

import (
	"context"
	"encoding/json"
	"errors"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/meriem52/cloud-native-platform/services/orders/internal/order"
)

const validOrder = `{"customer_id":"cust-1","currency":"EUR","items":[{"sku":"SKU-1001","quantity":2,"unit_price_cents":8900}]}`

func setup(t *testing.T) (*Server, *httptest.Server) {
	t.Helper()
	s := New(order.NewMemoryRepository(), slog.New(slog.NewTextHandler(io.Discard, nil)))
	ts := httptest.NewServer(s.Handler())
	t.Cleanup(ts.Close)
	return s, ts
}

func call(t *testing.T, method, url, body string, out any) int {
	t.Helper()
	req, _ := http.NewRequest(method, url, strings.NewReader(body))
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	defer resp.Body.Close()
	if out != nil {
		if err := json.NewDecoder(resp.Body).Decode(out); err != nil {
			t.Fatalf("decode: %v", err)
		}
	}
	return resp.StatusCode
}

func TestCreateAndReadOrder(t *testing.T) {
	_, ts := setup(t)

	var created order.Order
	if code := call(t, http.MethodPost, ts.URL+"/v1/orders", validOrder, &created); code != http.StatusCreated {
		t.Fatalf("create: %d", code)
	}
	if created.TotalCents != 17800 || created.Status != order.StatusPending {
		t.Fatalf("unexpected order: %+v", created)
	}

	var got order.Order
	if code := call(t, http.MethodGet, ts.URL+"/v1/orders/"+created.ID, "", &got); code != http.StatusOK || got.ID != created.ID {
		t.Fatalf("get: %d %+v", code, got)
	}

	var list struct{ Items []order.Order }
	if code := call(t, http.MethodGet, ts.URL+"/v1/orders?customer_id=cust-1", "", &list); code != http.StatusOK || len(list.Items) != 1 {
		t.Fatalf("list: %d %+v", code, list)
	}
}

func TestErrors(t *testing.T) {
	s, ts := setup(t)
	tests := []struct {
		name   string
		method string
		path   string
		body   string
		want   int
	}{
		{"malformed json", http.MethodPost, "/v1/orders", `{`, http.StatusBadRequest},
		{"unknown field", http.MethodPost, "/v1/orders", `{"customer":"x"}`, http.StatusBadRequest},
		{"validation", http.MethodPost, "/v1/orders", `{"customer_id":"","currency":"EUR","items":[]}`, http.StatusUnprocessableEntity},
		{"not found", http.MethodGet, "/v1/orders/unknown", "", http.StatusNotFound},
		{"list without customer", http.MethodGet, "/v1/orders", "", http.StatusBadRequest},
		{"healthz", http.MethodGet, "/healthz", "", http.StatusOK},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			if code := call(t, tt.method, ts.URL+tt.path, tt.body, nil); code != tt.want {
				t.Fatalf("got %d, want %d", code, tt.want)
			}
		})
	}

	var p problem
	call(t, http.MethodPost, ts.URL+"/v1/orders", `{"customer_id":"","currency":"EUR","items":[]}`, &p)
	if len(p.Details) != 2 {
		t.Fatalf("expected 2 validation details, got %+v", p)
	}

	s.SetReady(false)
	if code := call(t, http.MethodGet, ts.URL+"/readyz", "", nil); code != http.StatusServiceUnavailable {
		t.Fatalf("readyz: %d", code)
	}
}

type failingRepo struct{ *order.MemoryRepository }

func (failingRepo) Ping(context.Context) error { return errors.New("connection refused") }

func TestReadinessChecksDatabase(t *testing.T) {
	s := New(failingRepo{order.NewMemoryRepository()}, slog.New(slog.NewTextHandler(io.Discard, nil)))
	ts := httptest.NewServer(s.Handler())
	defer ts.Close()
	if code := call(t, http.MethodGet, ts.URL+"/readyz", "", nil); code != http.StatusServiceUnavailable {
		t.Fatalf("readyz with failing db: %d", code)
	}
}

type recordingPublisher struct {
	published []string
	err       error
}

func (p *recordingPublisher) PublishOrderCreated(_ context.Context, o order.Order) error {
	p.published = append(p.published, o.ID)
	return p.err
}

func TestCreatePublishesOrderCreated(t *testing.T) {
	for _, pubErr := range []error{nil, errors.New("nats down")} {
		pub := &recordingPublisher{err: pubErr}
		s := New(order.NewMemoryRepository(), slog.New(slog.NewTextHandler(io.Discard, nil)), WithPublisher(pub))
		ts := httptest.NewServer(s.Handler())
		var created order.Order
		// A publish failure is logged but the committed order is still returned.
		if code := call(t, http.MethodPost, ts.URL+"/v1/orders", validOrder, &created); code != http.StatusCreated {
			t.Fatalf("create (publish err=%v): %d", pubErr, code)
		}
		ts.Close()
		if len(pub.published) != 1 || pub.published[0] != created.ID {
			t.Fatalf("expected one event for %s, got %v", created.ID, pub.published)
		}
	}
}
