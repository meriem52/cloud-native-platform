// Faux backend pour les tests : routes /api/... -> réponse JSON, et journal des appels.
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { render } from "@testing-library/react";
import type { ReactElement } from "react";
import { vi } from "vitest";

type Handler = (url: URL, init?: RequestInit) => { status?: number; body: unknown };

export const PRODUCTS = [
  { sku: "SKU-1001", name: "Mechanical keyboard", price_cents: 8900, currency: "EUR" },
  { sku: "SKU-1002", name: "27\" 4K monitor", price_cents: 32900, currency: "EUR" },
];

export const SUMMARY = {
  orders: 10,
  reserved: 8,
  rejected: 1,
  pending: 1,
  revenue_cents: 123456,
  average_order_cents: 15432,
  rejection_rate: 0.1111,
};

export function defaultRoutes(): Record<string, Handler> {
  return {
    "GET /api/catalog/v1/products": () => ({ body: { items: PRODUCTS } }),
    "GET /api/inventory/v1/stock/SKU-1001": () => ({
      body: { sku: "SKU-1001", on_hand: 120, reserved: 3, available: 117 },
    }),
    "GET /api/inventory/v1/stock/SKU-1002": () => ({
      body: { sku: "SKU-1002", on_hand: 15, reserved: 0, available: 15 },
    }),
    "GET /api/analytics/v1/analytics/summary": () => ({ body: SUMMARY }),
    "GET /api/analytics/v1/analytics/daily": (url) => {
      const days = Number(url.searchParams.get("days"));
      return {
        body: Array.from({ length: days }, (_, i) => ({
          day: `2026-12-${String(i + 1).padStart(2, "0")}`,
          orders: i,
          revenue_cents: i * 1000,
        })),
      };
    },
    "GET /api/analytics/v1/analytics/top-products": () => ({
      body: [
        { sku: "SKU-1002", quantity: 7, orders: 5 },
        { sku: "SKU-9999", quantity: 2, orders: 2 },
      ],
    }),
  };
}

export function mockApi(routes: Record<string, Handler> = defaultRoutes()) {
  const calls: { method: string; path: string; body?: unknown }[] = [];
  const fetchMock = vi.fn(async (input: RequestInfo | URL, init?: RequestInit) => {
    const url = new URL(String(input), "http://localhost");
    const method = init?.method ?? "GET";
    calls.push({
      method,
      path: url.pathname + url.search,
      body: init?.body ? JSON.parse(String(init.body)) : undefined,
    });
    const handler = routes[`${method} ${url.pathname}`];
    if (!handler) return new Response(JSON.stringify({ error: "not found" }), { status: 404 });
    const { status = 200, body } = handler(url, init);
    return new Response(JSON.stringify(body), {
      status,
      headers: { "Content-Type": "application/json" },
    });
  });
  vi.stubGlobal("fetch", fetchMock);
  return { calls, routes };
}

export function renderWithClient(ui: ReactElement) {
  const client = new QueryClient({ defaultOptions: { queries: { retry: false } } });
  return { client, ...render(<QueryClientProvider client={client}>{ui}</QueryClientProvider>) };
}
