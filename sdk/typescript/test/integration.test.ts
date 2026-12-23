import assert from "node:assert/strict";
import { test } from "node:test";
import { FeatureGateClient } from "../src/index.js";

// Runs against a real FeatureGate server with the demo workspace. Get a staging
// key with bin/rails demo:key and pass it as FEATUREGATE_API_KEY.
const apiKey = process.env["FEATUREGATE_API_KEY"];
const baseUrl = process.env["FEATUREGATE_BASE_URL"] ?? "http://127.0.0.1:3000";
const skip = apiKey ? false : "FEATUREGATE_API_KEY is not set";
const connect = (key = apiKey ?? "") => new FeatureGateClient({ apiKey: key, baseUrl, timeoutMs: 5000, allowHttp: true });
const context = { targeting_key: "customer-42", plan: "beta", app_version: 6 };

test("every value type", { skip }, async () => {
  const client = connect();
  assert.equal(await client.boolean("new-checkout", context, false), true);
  assert.ok(["one-tap", "green", "control"].includes(await client.string("checkout-button", context, "none")));
  assert.equal(await client.number("free-shipping-from", context, 0), 100);
  assert.deepEqual(await client.json("search-ranking", context, {}), { algorithm: "semantic", boost: 1.4 });
});

test("details and problems", { skip }, async () => {
  const client = connect();
  const found = await client.evaluate("search-ranking", context, {});
  assert.deepEqual([found.variationKey, found.reason, found.source, typeof found.version], ["semantic", "SEGMENT_MATCH", "api", "number"]);
  const unknown = await client.evaluate("no-such-flag", context, "mine");
  assert.deepEqual([unknown.value, unknown.reason, unknown.source], ["mine", "FLAG_NOT_FOUND", "default"]);
  assert.equal((await client.evaluate("new-checkout", { nested: { a: 1 } } as never, false)).reason, "INVALID_CONTEXT");
  assert.equal(await client.boolean("checkout-button", context, false), false);
});

test("batch", { skip }, async () => {
  const results = await connect().evaluateAll({ "new-checkout": false, "maintenance-mode": true, "no-such-flag": 7 }, context);
  assert.deepEqual(Object.values(results).map((result) => result.value), [true, false, 7]);
  assert.deepEqual(Object.values(results).map((result) => result.reason), ["DEFAULT", "OFF", "FLAG_NOT_FOUND"]);
});

test("a wrong key gets the default", { skip }, async () => {
  const { value, reason } = await connect("fgk_000000000000_wrong").evaluate("new-checkout", context, false);
  assert.deepEqual([value, reason], [false, "ERROR"]);
});
