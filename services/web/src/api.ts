// Client typé des API ShopFlow, toutes servies par le gateway sous /api (même origine).

export interface Product {
  sku: string;
  name: string;
  price_cents: number;
  currency: string;
}

export interface Stock {
  sku: string;
  on_hand: number;
  reserved: number;
  available: number;
}

export interface OrderLine {
  sku: string;
  quantity: number;
  unit_price_cents: number;
}

export interface Order {
  id: string;
  status: string;
  total_cents: number;
  currency: string;
}

export interface Summary {
  orders: number;
  reserved: number;
  rejected: number;
  pending: number;
  revenue_cents: number;
  average_order_cents: number;
  rejection_rate: number;
}

export interface DailyPoint {
  day: string;
  orders: number;
  revenue_cents: number;
}

export interface ProductSales {
  sku: string;
  quantity: number;
  orders: number;
}

export class ApiError extends Error {
  constructor(
    readonly status: number,
    message: string,
  ) {
    super(message);
    this.name = "ApiError";
  }
}

async function request<T>(path: string, init?: RequestInit): Promise<T> {
  const response = await fetch(`/api${path}`, {
    ...init,
    headers: { Accept: "application/json", ...init?.headers },
  });
  if (!response.ok) {
    let message = `${response.status} ${response.statusText}`;
    try {
      const body = (await response.json()) as { error?: string; detail?: string };
      message = body.error ?? body.detail ?? message;
    } catch {
      // corps vide ou non JSON : on garde le statut HTTP
    }
    throw new ApiError(response.status, message);
  }
  return (await response.json()) as T;
}

export const api = {
  products: async () => (await request<{ items: Product[] }>("/catalog/v1/products")).items,
  stock: (sku: string) => request<Stock>(`/inventory/v1/stock/${encodeURIComponent(sku)}`),
  summary: () => request<Summary>("/analytics/v1/analytics/summary"),
  daily: (days: number) => request<DailyPoint[]>(`/analytics/v1/analytics/daily?days=${days}`),
  topProducts: (limit: number) =>
    request<ProductSales[]>(`/analytics/v1/analytics/top-products?limit=${limit}`),
  createOrder: (customerId: string, items: OrderLine[]) =>
    request<Order>("/orders/v1/orders", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ customer_id: customerId, currency: "EUR", items }),
    }),
};
