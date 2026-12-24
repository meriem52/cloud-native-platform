import { useQuery } from "@tanstack/react-query";

import { formatCents, formatPercent } from "../format";
import { summaryQuery } from "../queries";
import { QueryState } from "./QueryState";

export function SummaryCards() {
  const query = useQuery(summaryQuery);
  return (
    <QueryState query={query} label="des indicateurs">
      {(s) => (
        <dl className="cards" aria-label="Indicateurs">
          <div className="card">
            <dt>Chiffre d'affaires</dt>
            <dd>{formatCents(s.revenue_cents)}</dd>
          </div>
          <div className="card">
            <dt>Commandes</dt>
            <dd>{s.orders}</dd>
            <small>
              {s.reserved} réservées · {s.rejected} rejetées · {s.pending} en attente
            </small>
          </div>
          <div className="card">
            <dt>Panier moyen</dt>
            <dd>{formatCents(s.average_order_cents)}</dd>
          </div>
          <div className="card">
            <dt>Taux de rejet</dt>
            <dd>{formatPercent(s.rejection_rate)}</dd>
          </div>
        </dl>
      )}
    </QueryState>
  );
}
