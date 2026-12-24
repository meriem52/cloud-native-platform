import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { StrictMode } from "react";
import { createRoot } from "react-dom/client";

import { App } from "./App";
import "./styles.css";

const queryClient = new QueryClient({
  defaultOptions: {
    // Une erreur 4xx ne se corrige pas en réessayant ; une 5xx ou une coupure réseau, si.
    queries: {
      retry: (failures, error) =>
        failures < 3 && !("status" in error && Number(error.status) < 500),
    },
  },
});

const root = document.getElementById("root");
if (!root) throw new Error("#root introuvable");
createRoot(root).render(
  <StrictMode>
    <QueryClientProvider client={queryClient}>
      <App />
    </QueryClientProvider>
  </StrictMode>,
);
