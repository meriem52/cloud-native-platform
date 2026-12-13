#!/usr/bin/env bash
# End-to-end smoke test of the ShopFlow stack through the gateway.
# Usage: BASE_URL=http://localhost:8080 ./scripts/smoke-test.sh
set -euo pipefail

BASE_URL="${BASE_URL:-http://localhost:8080}"
SKU="${SKU:-SKU-1003}"
pass=0

log()  { printf '\033[36m==>\033[0m %s\n' "$*"; }
ok()   { printf '\033[32m  ok\033[0m %s\n' "$*"; pass=$((pass + 1)); }
fail() { printf '\033[31mFAIL\033[0m %s\n' "$*" >&2; exit 1; }

# json <file> <python expression on `d`>
json() { python3 -c "import json,sys; d=json.load(open(sys.argv[1])); print($2)" "$1"; }

wait_ready() {
  log "Waiting for the stack behind ${BASE_URL}"
  for path in /healthz /api/catalog/readyz /api/orders/readyz /api/inventory/readyz; do
    for i in $(seq 1 60); do
      if curl -fs -o /dev/null "${BASE_URL}${path}"; then ok "${path} ready"; break; fi
      [[ $i -eq 60 ]] && fail "${path} not ready after 60s"
      sleep 1
    done
  done
}

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

wait_ready

log "Catalog lists products"
curl -fsS "${BASE_URL}/api/catalog/v1/products" -o "$tmp/products.json"
price="$(json "$tmp/products.json" "next(p['price_cents'] for p in d['items'] if p['sku']=='${SKU}')")"
ok "price of ${SKU} is ${price} cents"

log "Stock before the order"
curl -fsS "${BASE_URL}/api/inventory/v1/stock/${SKU}" -o "$tmp/stock-before.json"
before="$(json "$tmp/stock-before.json" "d['available']")"
ok "available=${before}"

log "Create an order (request ID must be echoed)"
req_id="smoke-$(date +%s)"
status="$(curl -sS -o "$tmp/order.json" -D "$tmp/headers.txt" -w '%{http_code}' \
  -H "X-Request-ID: ${req_id}" -H 'Content-Type: application/json' \
  -d "{\"customer_id\":\"smoke\",\"currency\":\"EUR\",\"items\":[{\"sku\":\"${SKU}\",\"quantity\":2,\"unit_price_cents\":${price}}]}" \
  "${BASE_URL}/api/orders/v1/orders")"
[[ "$status" == 201 ]] || fail "expected 201, got ${status}: $(cat "$tmp/order.json")"
grep -qi "^x-request-id: ${req_id}" "$tmp/headers.txt" || fail "X-Request-ID not echoed"
order_id="$(json "$tmp/order.json" "d['id']")"
ok "order ${order_id} created, total $(json "$tmp/order.json" "d['total_cents']") cents"

log "Order is persisted"
curl -fsS "${BASE_URL}/api/orders/v1/orders/${order_id}" -o /dev/null && ok "GET order"

log "Inventory reserves stock asynchronously (OrderCreated via NATS)"
for i in $(seq 1 30); do
  curl -fsS "${BASE_URL}/api/inventory/v1/stock/${SKU}" -o "$tmp/stock-after.json"
  after="$(json "$tmp/stock-after.json" "d['available']")"
  if [[ "$after" -eq $((before - 2)) ]]; then ok "available ${before} -> ${after}"; break; fi
  [[ $i -eq 30 ]] && fail "stock not reserved after 30s (available=${after})"
  sleep 1
done

log "Saga confirms the order (orders <- orders.inventory.reserved)"
for i in $(seq 1 30); do
  curl -fsS "${BASE_URL}/api/orders/v1/orders/${order_id}" -o "$tmp/order-status.json"
  status="$(json "$tmp/order-status.json" "d['status']")"
  if [[ "$status" == CONFIRMED ]]; then ok "order ${order_id} CONFIRMED"; break; fi
  [[ $i -eq 30 ]] && fail "order still ${status} after 30s"
  sleep 1
done

log "Saga rejects an order that exceeds the stock"
curl -fsS -H 'Content-Type: application/json' \
  -d "{\"customer_id\":\"smoke\",\"currency\":\"EUR\",\"items\":[{\"sku\":\"${SKU}\",\"quantity\":1000,\"unit_price_cents\":${price}}]}" \
  "${BASE_URL}/api/orders/v1/orders" -o "$tmp/big-order.json"
big_id="$(json "$tmp/big-order.json" "d['id']")"
for i in $(seq 1 30); do
  curl -fsS "${BASE_URL}/api/orders/v1/orders/${big_id}" -o "$tmp/big-status.json"
  status="$(json "$tmp/big-status.json" "d['status']")"
  if [[ "$status" == REJECTED ]]; then ok "order ${big_id} REJECTED"; break; fi
  [[ $i -eq 30 ]] && fail "order still ${status} after 30s"
  sleep 1
done

log "Validation errors are reported"
status="$(curl -sS -o /dev/null -w '%{http_code}' -H 'Content-Type: application/json' \
  -d '{"customer_id":"","currency":"EUR","items":[]}' "${BASE_URL}/api/orders/v1/orders")"
[[ "$status" == 422 ]] || fail "expected 422, got ${status}"
ok "422 on invalid order"

log "Unknown routes are rejected"
status="$(curl -sS -o /dev/null -w '%{http_code}' "${BASE_URL}/api/unknown/x")"
[[ "$status" == 404 ]] || fail "expected 404, got ${status}"
ok "404 on unknown route"

printf '\n\033[32m%d checks passed\033[0m\n' "$pass"
