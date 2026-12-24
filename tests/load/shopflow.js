// Test de charge ShopFlow (J48) : trafic réaliste à travers la gateway, seuils dérivés des SLO
// (deploy/observability/slos/*.yaml). Le test échoue, et la CI avec, si un seuil est franchi.
//
//   k6 run -e BASE_URL=http://localhost:8080 tests/load/shopflow.js
//
// Profil : 70 % de consultation du catalogue, 20 % de lecture de stock, 10 % de commandes, à débit
// constant (le débit ne baisse pas quand le système ralentit, contrairement à un nombre fixe de VU).
import http from 'k6/http';
import { check, fail } from 'k6';
import { Counter } from 'k6/metrics';

const BASE_URL = __ENV.BASE_URL || 'http://localhost:8080';
// Sous la limite de débit de la gateway (RATE_LIMIT_RPS=50 dans compose.yaml, par client).
const RATE = Number(__ENV.RATE || 30);
const DURATION = __ENV.DURATION || '2m';
const SKU = __ENV.SKU || 'SKU-1003';

const ordersCreated = new Counter('shopflow_orders_created');

export const options = {
  scenarios: {
    browse: {
      executor: 'constant-arrival-rate', exec: 'browse',
      rate: Math.round(RATE * 0.7), timeUnit: '1s', duration: DURATION,
      preAllocatedVUs: 10, maxVUs: 50,
    },
    stock: {
      executor: 'constant-arrival-rate', exec: 'stock',
      rate: Math.round(RATE * 0.2), timeUnit: '1s', duration: DURATION,
      preAllocatedVUs: 5, maxVUs: 20,
    },
    checkout: {
      executor: 'constant-arrival-rate', exec: 'checkout',
      rate: Math.max(1, Math.round(RATE * 0.1)), timeUnit: '1s', duration: DURATION,
      preAllocatedVUs: 5, maxVUs: 20,
    },
  },
  thresholds: {
    // SLO de disponibilité de la gateway : 99,9 % des requêtes sans erreur.
    http_req_failed: ['rate<0.001'],
    // SLO de latence : 99 % des requêtes en moins de 250 ms (lectures) ; la commande, qui écrit en
    // base et publie un événement, a un objectif de 500 ms.
    'http_req_duration{scenario:browse}': ['p(99)<250'],
    'http_req_duration{scenario:stock}': ['p(99)<250'],
    'http_req_duration{scenario:checkout}': ['p(99)<500'],
    // Arrêt immédiat si plus d'1 % des contrôles échouent : inutile de prolonger un test perdu.
    checks: [{ threshold: 'rate>0.99', abortOnFail: true, delayAbortEval: '20s' }],
    // Le débit cible doit être tenu : pas de file d'itérations abandonnées faute de VU.
    dropped_iterations: ['count<10'],
  },
  summaryTrendStats: ['avg', 'p(50)', 'p(95)', 'p(99)', 'max'],
};

export function setup() {
  const res = http.get(`${BASE_URL}/api/catalog/v1/products`);
  if (res.status !== 200) fail(`catalogue indisponible : ${res.status}`);
  const product = res.json('items').find((p) => p.sku === SKU);
  if (!product) fail(`produit ${SKU} absent du catalogue`);
  return { price: product.price_cents };
}

export function browse() {
  const res = http.get(`${BASE_URL}/api/catalog/v1/products`, { tags: { name: 'GET /products' } });
  check(res, { 'catalogue 200': (r) => r.status === 200 });
}

export function stock() {
  const res = http.get(`${BASE_URL}/api/inventory/v1/stock/${SKU}`, { tags: { name: 'GET /stock/{sku}' } });
  check(res, { 'stock 200': (r) => r.status === 200 });
}

export function checkout(data) {
  const body = JSON.stringify({
    customer_id: `k6-${__VU}`,
    currency: 'EUR',
    items: [{ sku: SKU, quantity: 1, unit_price_cents: data.price }],
  });
  const res = http.post(`${BASE_URL}/api/orders/v1/orders`, body, {
    headers: { 'Content-Type': 'application/json', 'X-Request-ID': `k6-${__VU}-${__ITER}` },
    tags: { name: 'POST /orders' },
  });
  if (check(res, { 'commande 201': (r) => r.status === 201 })) ordersCreated.add(1);
}
