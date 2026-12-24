import type { UseQueryResult } from "@tanstack/react-query";
import type { ReactNode } from "react";

// Affiche le chargement ou l'erreur d'une requête, sinon son contenu.
export function QueryState<T>({
  query,
  label,
  children,
}: {
  query: UseQueryResult<T>;
  label: string;
  children: (data: T) => ReactNode;
}) {
  if (query.isPending) return <p className="muted">Chargement {label}…</p>;
  if (query.isError)
    return (
      <p role="alert" className="error">
        {label} indisponible : {query.error.message}{" "}
        <button type="button" onClick={() => void query.refetch()}>
          Réessayer
        </button>
      </p>
    );
  return <>{children(query.data)}</>;
}
