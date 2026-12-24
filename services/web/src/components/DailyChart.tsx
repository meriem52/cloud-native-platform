import { useQuery } from "@tanstack/react-query";
import { useState } from "react";

import { formatCents, formatDay } from "../format";
import { dailyQuery } from "../queries";
import { QueryState } from "./QueryState";

const RANGES = [7, 14, 30] as const;
const HEIGHT = 120;

// Histogramme SVG du chiffre d'affaires quotidien ; changer de période garde l'ancien
// graphique affiché pendant le chargement (placeholderData).
export function DailyChart() {
  const [days, setDays] = useState<number>(14);
  const query = useQuery({ ...dailyQuery(days), placeholderData: (previous) => previous });
  return (
    <section aria-labelledby="daily-title">
      <header className="section-header">
        <h2 id="daily-title">Ventes par jour</h2>
        <div role="group" aria-label="Période">
          {RANGES.map((range) => (
            <button
              key={range}
              type="button"
              aria-pressed={days === range}
              onClick={() => setDays(range)}
            >
              {range} j
            </button>
          ))}
        </div>
      </header>
      <QueryState query={query} label="des ventes">
        {(points) => {
          const max = Math.max(1, ...points.map((p) => p.revenue_cents));
          const width = 100 / Math.max(points.length, 1);
          return (
            <svg
              className="chart"
              viewBox={`0 0 100 ${HEIGHT}`}
              preserveAspectRatio="none"
              role="img"
              aria-label={`Chiffre d'affaires des ${points.length} derniers jours`}
            >
              {points.map((p, i) => {
                const h = (p.revenue_cents / max) * (HEIGHT - 4);
                return (
                  <rect
                    key={p.day}
                    x={i * width + width * 0.1}
                    y={HEIGHT - h}
                    width={width * 0.8}
                    height={h}
                  >
                    <title>{`${formatDay(p.day)} : ${p.orders} commandes, ${formatCents(p.revenue_cents)}`}</title>
                  </rect>
                );
              })}
            </svg>
          );
        }}
      </QueryState>
    </section>
  );
}
