package httpapi

import (
	"encoding/json"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/meriem52/cloud-native-platform/services/catalog/internal/product"
)

func newTestServer(t *testing.T) (*Server, *httptest.Server) {
	t.Helper()
	s := New(product.NewMemoryRepository(product.DemoProducts()...), slog.New(slog.NewTextHandler(io.Discard, nil)))
	ts := httptest.NewServer(s.Handler())
	t.Cleanup(ts.Close)
	return s, ts
}

func do(t *testing.T, method, url, body string) (*http.Response, map[string]any) {
	t.Helper()
	req, err := http.NewRequest(method, url, strings.NewReader(body))
	if err != nil {
		t.Fatal(err)
	}
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	defer resp.Body.Close()
	var out map[string]any
	_ = json.NewDecoder(resp.Body).Decode(&out)
	return resp, out
}

func TestProbes(t *testing.T) {
	s, ts := newTestServer(t)
	if resp, _ := do(t, http.MethodGet, ts.URL+"/healthz", ""); resp.StatusCode != http.StatusOK {
		t.Fatalf("healthz: %d", resp.StatusCode)
	}
	if resp, _ := do(t, http.MethodGet, ts.URL+"/readyz", ""); resp.StatusCode != http.StatusOK {
		t.Fatalf("readyz: %d", resp.StatusCode)
	}
	s.SetReady(false)
	if resp, _ := do(t, http.MethodGet, ts.URL+"/readyz", ""); resp.StatusCode != http.StatusServiceUnavailable {
		t.Fatalf("readyz after shutdown: %d", resp.StatusCode)
	}
}

func TestProductsAPI(t *testing.T) {
	_, ts := newTestServer(t)
	tests := []struct {
		name       string
		method     string
		path       string
		body       string
		wantStatus int
	}{
		{"list", http.MethodGet, "/v1/products", "", http.StatusOK},
		{"get existing", http.MethodGet, "/v1/products/SKU-1001", "", http.StatusOK},
		{"get missing", http.MethodGet, "/v1/products/NOPE", "", http.StatusNotFound},
		{"create", http.MethodPost, "/v1/products", `{"sku":"SKU-9","name":"Cable","price_cents":990,"currency":"EUR"}`, http.StatusCreated},
		{"create duplicate", http.MethodPost, "/v1/products", `{"sku":"SKU-9","name":"Cable","price_cents":990,"currency":"EUR"}`, http.StatusConflict},
		{"create invalid", http.MethodPost, "/v1/products", `{"sku":"SKU-10","name":"","price_cents":0,"currency":"EUR"}`, http.StatusUnprocessableEntity},
		{"create malformed", http.MethodPost, "/v1/products", `{"sku":`, http.StatusBadRequest},
		{"create unknown field", http.MethodPost, "/v1/products", `{"sku":"X","foo":1}`, http.StatusBadRequest},
		{"method not allowed", http.MethodDelete, "/v1/products/SKU-1001", "", http.StatusMethodNotAllowed},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			resp, _ := do(t, tt.method, ts.URL+tt.path, tt.body)
			if resp.StatusCode != tt.wantStatus {
				t.Fatalf("%s %s: got %d, want %d", tt.method, tt.path, resp.StatusCode, tt.wantStatus)
			}
		})
	}

	_, out := do(t, http.MethodGet, ts.URL+"/v1/products", "")
	if items, ok := out["items"].([]any); !ok || len(items) != 4 {
		t.Fatalf("expected 4 products after create, got %v", out["items"])
	}
}
