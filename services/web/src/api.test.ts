import { api, ApiError } from "./api";
import { mockApi } from "./test/server";

test("reads the error message of a failed call", async () => {
  mockApi({
    "POST /api/orders/v1/orders": () => ({ status: 422, body: { error: "unknown sku" } }),
  });
  const failure = api.createOrder("c1", [{ sku: "X", quantity: 1, unit_price_cents: 1 }]);
  await expect(failure).rejects.toEqual(new ApiError(422, "unknown sku"));
});

test("falls back to the HTTP status without a JSON body", async () => {
  vi.stubGlobal(
    "fetch",
    vi.fn(async () => new Response("bad gateway", { status: 502, statusText: "Bad Gateway" })),
  );
  await expect(api.summary()).rejects.toMatchObject({ status: 502, message: "502 Bad Gateway" });
});

test("unwraps the catalog list and escapes path parameters", async () => {
  const { calls } = mockApi();
  expect(await api.products()).toHaveLength(2);
  await api.stock("SKU 1/2").catch(() => undefined);
  expect(calls.at(-1)?.path).toBe("/api/inventory/v1/stock/SKU%201%2F2");
});
