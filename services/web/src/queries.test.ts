import { QueryClient } from "@tanstack/react-query";

import { summaryQuery } from "./queries";
import { mockApi, SUMMARY } from "./test/server";

test("polls the summary quickly while orders wait for the saga", async () => {
  mockApi();
  const client = new QueryClient();
  await client.fetchQuery(summaryQuery);
  const query = client.getQueryCache().find({ queryKey: summaryQuery.queryKey });
  const interval = summaryQuery.refetchInterval as (q: unknown) => number;
  expect(interval(query)).toBe(2_000);
  client.setQueryData(summaryQuery.queryKey, { ...SUMMARY, pending: 0 });
  expect(interval(query)).toBe(30_000);
});
