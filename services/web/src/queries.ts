// Requêtes et mutations TanStack Query : clés hiérarchiques, durées de fraîcheur par nature de donnée
// et invalidation ciblée après une commande.
import { queryOptions, useMutation, useQueryClient } from "@tanstack/react-query";

import { api, type OrderLine } from "./api";

export const keys = {
  products: ["catalog", "products"] as const,
  stock: (sku: string) => ["inventory", "stock", sku] as const,
  analytics: ["analytics"] as const,
  summary: ["analytics", "summary"] as const,
  daily: (days: number) => ["analytics", "daily", days] as const,
  topProducts: (limit: number) => ["analytics", "top-products", limit] as const,
};

// Le catalogue change rarement : cinq minutes de fraîcheur, pas de refetch au focus.
export const productsQuery = queryOptions({
  queryKey: keys.products,
  queryFn: api.products,
  staleTime: 5 * 60_000,
  refetchOnWindowFocus: false,
});

export const stockQuery = (sku: string) =>
  queryOptions({ queryKey: keys.stock(sku), queryFn: () => api.stock(sku), staleTime: 10_000 });

// La saga est asynchrone : tant que des commandes attendent leur réservation, la synthèse est
// relue toutes les deux secondes, puis toutes les trente.
export const summaryQuery = queryOptions({
  queryKey: keys.summary,
  queryFn: api.summary,
  refetchInterval: (query) => ((query.state.data?.pending ?? 0) > 0 ? 2_000 : 30_000),
});

export const dailyQuery = (days: number) =>
  queryOptions({ queryKey: keys.daily(days), queryFn: () => api.daily(days), staleTime: 30_000 });

export const topProductsQuery = (limit: number) =>
  queryOptions({
    queryKey: keys.topProducts(limit),
    queryFn: () => api.topProducts(limit),
    staleTime: 30_000,
  });

export function useCreateOrder() {
  const client = useQueryClient();
  return useMutation({
    mutationFn: ({ customerId, items }: { customerId: string; items: OrderLine[] }) =>
      api.createOrder(customerId, items),
    onSuccess: async (_order, { items }) => {
      // Les chiffres et les stocks touchés sont périmés : TanStack les relit s'ils sont affichés.
      await Promise.all([
        client.invalidateQueries({ queryKey: keys.analytics }),
        ...items.map((line) => client.invalidateQueries({ queryKey: keys.stock(line.sku) })),
      ]);
    },
  });
}
