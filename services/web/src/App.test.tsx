import { screen, waitFor, within } from "@testing-library/react";
import userEvent from "@testing-library/user-event";

import { App } from "./App";
import { mockApi, renderWithClient, SUMMARY } from "./test/server";

test("shows the analytics computed by the analytics service", async () => {
  mockApi();
  renderWithClient(<App />);

  const cards = await screen.findByLabelText("Indicateurs");
  expect(within(cards).getByText("10")).toBeInTheDocument();
  expect(within(cards).getByText(/8 réservées · 1 rejetées · 1 en attente/)).toBeInTheDocument();
  expect(within(cards).getByText(/11,1/)).toBeInTheDocument();

  // Meilleures ventes : nom du catalogue quand il existe, sinon le SKU.
  const top = screen.getByRole("region", { name: "Meilleures ventes" });
  expect(await within(top).findByText("27\" 4K monitor")).toBeInTheDocument();
  expect(within(top).getByText("SKU-9999")).toBeInTheDocument();
});

test("switches the sales range", async () => {
  const { calls } = mockApi();
  const { container } = renderWithClient(<App />);
  await waitFor(() => expect(container.querySelectorAll(".chart rect")).toHaveLength(14));

  await userEvent.click(screen.getByRole("button", { name: "30 j" }));
  await waitFor(() => expect(container.querySelectorAll(".chart rect")).toHaveLength(30));
  expect(screen.getByRole("button", { name: "30 j" })).toHaveAttribute("aria-pressed", "true");
  expect(calls.some((c) => c.path === "/api/analytics/v1/analytics/daily?days=30")).toBe(true);
});

test("reports an unavailable service and retries on demand", async () => {
  const { routes } = mockApi();
  routes["GET /api/analytics/v1/analytics/summary"] = () => ({
    status: 503,
    body: { detail: "replaying events" },
  });
  renderWithClient(<App />);
  const alert = await screen.findByText(/des indicateurs indisponible : replaying events/);

  routes["GET /api/analytics/v1/analytics/summary"] = () => ({
    body: { ...SUMMARY, orders: 42 },
  });
  await userEvent.click(within(alert).getByRole("button", { name: "Réessayer" }));
  expect(await screen.findByText("42")).toBeInTheDocument();
});
