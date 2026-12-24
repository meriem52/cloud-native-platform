import { formatCents, formatDay, formatPercent } from "./format";

test("formats money, ratios and days in French", () => {
  expect(formatCents(123456).replace(/\s/g, " ")).toBe("1 234,56 €");
  expect(formatPercent(0.1234)).toMatch(/^12,3\s?%$/);
  expect(formatDay("2026-12-24")).toBe("24/12");
});
