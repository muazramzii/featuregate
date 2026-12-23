import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";
import type { Context, Json } from "../src/index.js";
import { ACCEPTED, start, type Answer } from "./server.js";

interface Case {
  name: string;
  method: "boolean" | "string" | "number" | "json";
  default: Json;
  answers: Answer[];
  expect: { value: Json; variation_key: string | null; reason: string; version: number | null; source: string; requests: number };
}

const contract = JSON.parse(readFileSync(new URL("../../../contract/cases.json", import.meta.url), "utf8")) as {
  request: { context: Context };
  report: { recorded: [string, boolean][]; outcomes: unknown[] };
  cases: Case[];
};

for (const example of contract.cases) {
  test(`contract: ${example.name}`, async (t) => {
    const { context } = contract.request;
    const typed = await start(t, example.answers);
    const call = typed.client[example.method] as (key: string, context: Context, defaultValue: Json) => Promise<Json>;
    assert.deepEqual(await call.call(typed.client, "new-checkout", context, example.default), example.expect.value);
    assert.equal(typed.requests.length, example.expect.requests);

    // evaluate() has no type to compare with, so that case only applies above.
    if (example.name === "a flag of another type") return;
    const { client } = await start(t, example.answers);
    const { value, variationKey, reason, version, source } = await client.evaluate("new-checkout", context, example.default);
    assert.deepEqual({ value, variation_key: variationKey, reason, version, source, requests: example.expect.requests }, example.expect);
  });
}

test("sends the documented request", async (t) => {
  const { client, requests } = await start(t, contract.cases[0]!.answers);
  await client.boolean("new-checkout", { targeting_key: "demo-123", plan: "pro" }, false);
  assert.equal(`${requests[0]!.method} ${requests[0]!.url}`, "POST /api/v1/evaluate");
  assert.equal(requests[0]!.headers.authorization, "Bearer fgk_test_not-a-real-key");
  assert.equal(requests[0]!.headers["content-type"], "application/json");
  assert.deepEqual(requests[0]!.body, contract.request);
});

test("reports the documented totals", async (t) => {
  const { client, requests } = await start(t, [ACCEPTED]);
  for (const [variation, ok] of contract.report.recorded) client.record("new-checkout", variation, { ok });
  assert.equal(await client.flush(), true);
  assert.equal(`${requests[0]!.method} ${requests[0]!.url}`, "POST /api/v1/outcomes");
  assert.match(String(requests[0]!.body["report_id"]), /^[A-Za-z0-9_-]{8,64}$/);
  assert.deepEqual(requests[0]!.body["outcomes"], contract.report.outcomes);
});
