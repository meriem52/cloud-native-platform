import { useQueries, useQuery } from "@tanstack/react-query";
import { type FormEvent, useState } from "react";

import type { Product } from "../api";
import { formatCents } from "../format";
import { productsQuery, stockQuery, useCreateOrder } from "../queries";
import { QueryState } from "./QueryState";

// Catalogue avec le stock de chaque produit (une requête par SKU, en parallèle) et un panier qui
// passe la commande par une mutation.
export function Shop() {
  const products = useQuery(productsQuery);
  return (
    <section aria-labelledby="shop-title">
      <h2 id="shop-title">Catalogue</h2>
      <QueryState query={products} label="du catalogue">
        {(items) => <Catalog products={items} />}
      </QueryState>
    </section>
  );
}

function Catalog({ products }: { products: Product[] }) {
  const [cart, setCart] = useState<Record<string, number>>({});
  const [customerId, setCustomerId] = useState("web-demo");
  const stocks = useQueries({ queries: products.map((p) => stockQuery(p.sku)) });
  const order = useCreateOrder();

  const lines = products
    .filter((p) => (cart[p.sku] ?? 0) > 0)
    .map((p) => ({ sku: p.sku, quantity: cart[p.sku] ?? 0, unit_price_cents: p.price_cents }));
  const total = lines.reduce((sum, l) => sum + l.quantity * l.unit_price_cents, 0);

  const add = (sku: string, delta: number) =>
    setCart((current) => ({ ...current, [sku]: Math.max(0, (current[sku] ?? 0) + delta) }));

  const submit = (event: FormEvent) => {
    event.preventDefault();
    order.mutate({ customerId, items: lines }, { onSuccess: () => setCart({}) });
  };

  return (
    <form onSubmit={submit}>
      <table>
        <thead>
          <tr>
            <th scope="col">Produit</th>
            <th scope="col">Prix</th>
            <th scope="col">Disponible</th>
            <th scope="col">Panier</th>
          </tr>
        </thead>
        <tbody>
          {products.map((p, i) => {
            const stock = stocks[i];
            const quantity = cart[p.sku] ?? 0;
            return (
              <tr key={p.sku}>
                <td>{p.name}</td>
                <td>{formatCents(p.price_cents)}</td>
                <td>{stock?.data ? stock.data.available : stock?.isError ? "?" : "…"}</td>
                <td className="qty">
                  <button
                    type="button"
                    aria-label={`Retirer ${p.name}`}
                    disabled={quantity === 0}
                    onClick={() => add(p.sku, -1)}
                  >
                    −
                  </button>
                  <output aria-label={`Quantité ${p.name}`}>{quantity}</output>
                  <button type="button" aria-label={`Ajouter ${p.name}`} onClick={() => add(p.sku, 1)}>
                    +
                  </button>
                </td>
              </tr>
            );
          })}
        </tbody>
      </table>
      <div className="checkout">
        <label>
          Client{" "}
          <input
            value={customerId}
            onChange={(e) => setCustomerId(e.target.value)}
            required
            maxLength={64}
          />
        </label>
        <strong>Total : {formatCents(total)}</strong>
        <button type="submit" disabled={lines.length === 0 || order.isPending}>
          {order.isPending ? "Envoi…" : "Commander"}
        </button>
      </div>
      {order.isSuccess && (
        <p role="status" className="success">
          Commande {order.data.id.slice(0, 8)} créée ({formatCents(order.data.total_cents)}), en
          attente de réservation du stock.
        </p>
      )}
      {order.isError && (
        <p role="alert" className="error">
          Commande refusée : {order.error.message}
        </p>
      )}
    </form>
  );
}
