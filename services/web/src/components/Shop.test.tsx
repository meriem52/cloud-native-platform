import { screen, waitFor } from "@testing-library/react";
import userEvent from "@testing-library/user-event";

import { keys } from "../queries";
import { mockApi, renderWithClient } from "../test/server";
import { Shop } from "./Shop";

test("lists products with their available stock", async () => {
  mockApi();
  renderWithClient(<Shop />);
  expect(await screen.findByText("Mechanical keyboard")).toBeInTheDocument();
  expect(await screen.findByText("117")).toBeInTheDocument();
  expect(screen.getByText("15")).toBeInTheDocument();
});

test("places an order from the cart and refreshes analytics and stock", async () => {
  const { calls, routes } = mockApi();
  routes["POST /api/orders/v1/orders"] = () => ({
    status: 201,
    body: { id: "0f8d2c5e-aaaa", status: "PENDING", total_cents: 26700, currency: "EUR" },
  });
  const { client } = renderWithClient(<Shop />);
  const user = userEvent.setup();

  await user.click(await screen.findByRole("button", { name: "Ajouter Mechanical keyboard" }));
  await user.click(screen.getByRole("button", { name: "Ajouter Mechanical keyboard" }));
  await user.click(screen.getByRole("button", { name: "Ajouter Mechanical keyboard" }));
  await user.click(screen.getByRole("button", { name: "Retirer Mechanical keyboard" }));
  expect(screen.getByLabelText("Quantité Mechanical keyboard")).toHaveTextContent("2");
  expect(screen.getByText(/Total : 178,00/)).toBeInTheDocument();

  const invalidate = vi.spyOn(client, "invalidateQueries");
  await user.clear(screen.getByLabelText(/Client/));
  await user.type(screen.getByLabelText(/Client/), "alice");
  await user.click(screen.getByRole("button", { name: "Commander" }));

  expect(await screen.findByText(/Commande 0f8d2c5e créée/)).toHaveClass("success");
  const post = calls.find((c) => c.method === "POST");
  expect(post?.body).toEqual({
    customer_id: "alice",
    currency: "EUR",
    items: [{ sku: "SKU-1001", quantity: 2, unit_price_cents: 8900 }],
  });
  expect(invalidate).toHaveBeenCalledWith({ queryKey: keys.analytics });
  expect(invalidate).toHaveBeenCalledWith({ queryKey: keys.stock("SKU-1001") });
  // Le panier est vidé après succès.
  await waitFor(() =>
    expect(screen.getByLabelText("Quantité Mechanical keyboard")).toHaveTextContent("0"),
  );
  expect(screen.getByRole("button", { name: "Commander" })).toBeDisabled();
});

test("shows why an order was refused", async () => {
  const { routes } = mockApi();
  routes["POST /api/orders/v1/orders"] = () => ({ status: 422, body: { error: "invalid sku" } });
  renderWithClient(<Shop />);
  const user = userEvent.setup();
  await user.click(await screen.findByRole("button", { name: "Ajouter 27\" 4K monitor" }));
  await user.click(screen.getByRole("button", { name: "Commander" }));
  expect(await screen.findByRole("alert")).toHaveTextContent("Commande refusée : invalid sku");
});

test("marks a stock that cannot be read", async () => {
  const { routes } = mockApi();
  delete routes["GET /api/inventory/v1/stock/SKU-1002"];
  renderWithClient(<Shop />);
  expect(await screen.findByText("?")).toBeInTheDocument();
});
