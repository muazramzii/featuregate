import assert from "node:assert/strict";
import { test } from "node:test";
import { setTimeout as sleep } from "node:timers/promises";
import { ACCEPTED, DOWN, ON, start } from "./server.js";

const ids = (requests: { body: Record<string, unknown> }[]): unknown[] => requests.map((request) => request.body["report_id"]);

test("counts the variation that evaluate returned", async (t) => {
  const { client, requests } = await start(t, [ON, ACCEPTED]);
  const served = await client.evaluate("new-checkout", {}, false);
  client.record("new-checkout", served, { ok: false });
  assert.equal(await client.flush(), true);
  assert.deepEqual(requests[1]!.body["outcomes"], [{ flag_key: "new-checkout", variation_key: "on", ok: 0, errors: 1 }]);
});

test("does not count a default, because its variation is unknown", async (t) => {
  const { client, requests } = await start(t, [DOWN], { retries: 0 });
  client.record("new-checkout", await client.evaluate("new-checkout", {}, false), { ok: true });
  assert.equal(await client.flush(), true);
  assert.equal(requests.length, 1);
});

test("sends the totals on its own", async (t) => {
  const { client, requests } = await start(t, [ACCEPTED], { reportIntervalMs: 50 });
  client.record("new-checkout", "on", { ok: true });
  client.record("new-checkout", "on", { ok: true });
  assert.equal(requests.length, 0);
  await sleep(300);
  assert.deepEqual(requests.map((request) => request.body["outcomes"]), [[{ flag_key: "new-checkout", variation_key: "on", ok: 2, errors: 0 }]]);
});

test("repeats a report under the same id after a failure, and keeps newer results apart", async (t) => {
  const { client, requests } = await start(t, [DOWN, ACCEPTED], { retries: 0 });
  client.record("new-checkout", "on", { ok: true });
  assert.equal(await client.flush(), false);
  client.record("new-checkout", "on", { ok: false });
  assert.equal(await client.flush(), true);
  const [first, again, newer] = ids(requests);
  assert.equal(first, again);
  assert.notEqual(again, newer);
  assert.deepEqual(requests.slice(1).map((request) => request.body["outcomes"]), [
    [{ flag_key: "new-checkout", variation_key: "on", ok: 1, errors: 0 }],
    [{ flag_key: "new-checkout", variation_key: "on", ok: 0, errors: 1 }],
  ]);
});

test("drops a report the API refuses, and says so", async (t) => {
  const lines: string[] = [];
  const { client, requests } = await start(t, [{ status: 403, body: {} }, ACCEPTED], { logger: { warn: (line) => lines.push(line) } });
  client.record("new-checkout", "on", { ok: true });
  assert.equal(await client.flush(), false);
  assert.equal(await client.flush(), true);
  assert.equal(requests.length, 1);
  assert.deepEqual(lines, ["FeatureGate: results were not reported because the API answered 403"]);
});

test("says when the API doesn't know a flag", async (t) => {
  const lines: string[] = [];
  const { client } = await start(t, [{ status: 202, body: { accepted: 0, rejected: 1, duplicate: false } }], { logger: { warn: (line) => lines.push(line) } });
  client.record("typo", "on", { ok: true });
  await client.close();
  assert.match(lines[0]!, /doesn't know 1 of the reported flags/);
});

test("splits many variations into several reports", async (t) => {
  const { client, requests } = await start(t, [ACCEPTED]);
  for (let index = 0; index < 501; index++) client.record(`flag-${index}`, "on", { ok: true });
  assert.equal(await client.flush(), true);
  assert.deepEqual(requests.map((request) => (request.body["outcomes"] as unknown[]).length), [500, 1]);
});

test("rejects an interval that makes no sense", async (t) => {
  await assert.rejects(start(t, [ON], { reportIntervalMs: 0 }), /reportIntervalMs must be positive/);
});
