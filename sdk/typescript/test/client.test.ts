import assert from "node:assert/strict";
import { test } from "node:test";
import { inspect } from "node:util";
import { setTimeout as sleep } from "node:timers/promises";
import { FeatureGateClient, type Context } from "../src/index.js";
import { DOWN, KEY, ON, start } from "./server.js";

test("the timeout covers the retry", async (t) => {
  const { client, requests, baseUrl } = await start(t, [ON, { ...ON, delayMs: 2000 }], { timeoutMs: 300 });
  // The first fetch of a process loads Node's HTTP client, which can take longer than the timeout on a busy machine.
  await fetch(baseUrl, { method: "POST", body: "{}" });
  requests.length = 0;
  const started = performance.now();
  assert.equal(await client.boolean("new-checkout", {}, false), false);
  assert.ok(performance.now() - started < 600);
  assert.equal(requests.length, 1);
});

test("retries a dropped connection", async (t) => {
  const { client, requests } = await start(t, [{ hangUp: true }, ON]);
  assert.equal(await client.boolean("new-checkout", {}, false), true);
  assert.equal(requests.length, 2);
});

test("falls back when nothing listens", async (t) => {
  const { client, server } = await start(t, [ON]);
  server.closeAllConnections();
  await new Promise((resolve) => server.close(resolve));
  assert.deepEqual(await client.evaluate("new-checkout", {}, "mine"), { value: "mine", variationKey: null, reason: "ERROR", version: null, source: "default" });
});

test("never rejects for values that are not JSON", async (t) => {
  const { client } = await start(t, [ON], { lastKnownTtlMs: 1000 });
  const loop: Record<string, unknown> = {};
  loop["self"] = loop;
  assert.equal(await client.boolean("new-checkout", loop as Context, false), false);
  assert.equal(await client.boolean("new-checkout", { id: 1n } as unknown as Context, false), false);
  assert.equal(await client.boolean("new-checkout", null as unknown as Context, false), false);
});

test("batches in groups of 100 and fills in defaults", async (t) => {
  const results = Array.from({ length: 100 }, (_, index) => ({ flag_key: `flag-${index}`, value: index, variation_key: "v", reason: "DEFAULT", version: 1 }));
  const { client, requests } = await start(t, [{ status: 200, body: { results } }, DOWN]);
  const answers = await client.evaluateAll(Object.fromEntries(Array.from({ length: 101 }, (_, index) => [`flag-${index}`, -1])), { plan: "pro" });
  assert.equal(Object.keys(answers).length, 101);
  assert.equal(answers["flag-42"]!.value, 42);
  assert.deepEqual(answers["flag-100"], { value: -1, variationKey: null, reason: "ERROR", version: null, source: "default" });
  assert.deepEqual(requests.map((request) => request.body.flags.length), [100, 1, 1]);
  assert.deepEqual(requests[0]!.body["context"], { plan: "pro" });
});

test("the last known value is off by default", async (t) => {
  const { client } = await start(t, [ON, DOWN]);
  assert.equal(await client.boolean("new-checkout", {}, false), true);
  assert.equal(await client.boolean("new-checkout", {}, false), false);
});

test("the last known value is limited to its context and time", async (t) => {
  const { client } = await start(t, [ON, DOWN], { lastKnownTtlMs: 500 });
  await client.boolean("new-checkout", { plan: "pro", country: "MY" }, false);
  const again = await client.evaluate("new-checkout", { country: "MY", plan: "pro" }, false);
  assert.deepEqual([again.value, again.source], [true, "last-known"]);
  assert.equal(await client.boolean("new-checkout", { plan: "free" }, false), false);
  await sleep(550);
  assert.equal(await client.boolean("new-checkout", { plan: "pro", country: "MY" }, false), false);
});

test("a refused key does not get last known values", async (t) => {
  const { client } = await start(t, [ON, { status: 401, body: {} }], { lastKnownTtlMs: 60_000 });
  assert.equal(await client.boolean("new-checkout", {}, false), true);
  assert.equal(await client.boolean("new-checkout", {}, false), false);
});

test("logs a problem once and without secrets", async (t) => {
  const lines: string[] = [];
  const { client } = await start(t, [DOWN], { retries: 0, logger: { warn: (line) => lines.push(line) } });
  for (let index = 0; index < 3; index++) await client.boolean("new-checkout", { targeting_key: "customer-7", email: "a@b.example" }, false);
  assert.equal(lines.length, 1);
  assert.match(lines[0]!, /503/);
  assert.doesNotMatch(lines[0]!, /customer-7|a@b\.example|fgk_/);
  assert.doesNotMatch(inspect(client, { showHidden: true, depth: 5 }) + JSON.stringify(client), /fgk_/);
});

test("refuses unsafe settings", () => {
  const good = { apiKey: KEY, baseUrl: "https://flags.example.com" };
  const bad = [{ baseUrl: "http://flags.example.com" }, { baseUrl: "ftp://localhost" }, { baseUrl: "nonsense" }, { baseUrl: "https://user:pass@flags.example.com" }, { apiKey: " " }, { timeoutMs: 0 }];
  for (const options of bad) assert.throws(() => new FeatureGateClient({ ...good, ...options }), TypeError, inspect(options));
  assert.ok(new FeatureGateClient({ ...good, baseUrl: "http://web:3000", allowHttp: true }));
});
