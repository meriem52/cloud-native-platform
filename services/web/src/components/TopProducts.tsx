import { useQuery } from "@tanstack/react-query";

import { productsQuery, topProductsQuery } from "../queries";
import { QueryState } from "./QueryState";

// Les ventes viennent d'analytics, les noms du catalogue : deux requêtes en cache, jointes à l'affichage.
export function TopProducts() {
  const top = useQuery(topProductsQuery(5));
  const names = useQuery({
    ...productsQuery,
    select: (products) => new Map(products.map((p) => [p.sku, p.name])),
  });
  return (
    <section aria-labelledby="top-title">
      <h2 id="top-title">Meilleures ventes</h2>
      <QueryState query={top} label="des meilleures ventes">
        {(rows) =>
          rows.length === 0 ? (
            <p className="muted">Aucune vente pour l'instant.</p>
          ) : (
            <table>
              <thead>
                <tr>
                  <th scope="col">Produit</th>
                  <th scope="col">Quantité</th>
                  <th scope="col">Commandes</th>
                </tr>
              </thead>
              <tbody>
                {rows.map((row) => (
                  <tr key={row.sku}>
                    <td>{names.data?.get(row.sku) ?? row.sku}</td>
                    <td>{row.quantity}</td>
                    <td>{row.orders}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          )
        }
      </QueryState>
    </section>
  );
}
