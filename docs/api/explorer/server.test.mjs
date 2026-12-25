import { after, before, test } from "node:test";
import assert from "node:assert/strict";
import { createServer, request as httpRequest } from "node:http";
import { readFile } from "node:fs/promises";
import { createExplorer, serverUrls } from "./server.mjs";

const received = [];
const api = createServer(async (request, response) => {
  let body = "";
  for await (const chunk of request) body += chunk;
  received.push({ method: request.method, url: request.url, headers: request.headers, body });
  response.writeHead(422, { "content-type": "application/json", "x-request-id": "r-1", "set-cookie": "a=b" });
  response.end('{"from":"api"}');
});
let explorer, base;

const listen = (server) => new Promise((resolve) => server.listen(0, "127.0.0.1", () => resolve(`http://127.0.0.1:${server.address().port}`)));

before(async () => {
  const up = await listen(api);
  const closed = createServer();
  const down = await listen(closed);
  await new Promise((resolve) => closed.close(resolve));
  explorer = createExplorer([up, down]);
  base = await listen(explorer);
});

after(() => {
  api.close();
  explorer.close();
});

test("reads the servers from the API description", async () => {
  const servers = serverUrls(await readFile(new URL("../openapi.yaml", import.meta.url), "utf8"));
  assert.ok(servers.includes("http://localhost:3000"));
  assert.ok(servers.every((server) => URL.canParse(server)));
});

test("serves the page and everything it loads", async () => {
  for (const path of ["/", "/page.js", "/openapi.yaml", "/servers.json", "/swagger-ui.css", "/swagger-ui-bundle.js", "/favicon.png"]) {
    assert.equal((await fetch(base + path)).status, 200, path);
  }
});

test("passes a request and its answer on, without cookies", async () => {
  const response = await fetch(`${base}/servers/0/api/v1/evaluate`, {
    method: "POST",
    headers: { authorization: "Bearer key", "content-type": "application/json", cookie: "c=d" },
    body: '{"flag_key":"x"}'
  });
  assert.equal(response.status, 422);
  assert.equal(response.headers.get("x-request-id"), "r-1");
  assert.equal(response.headers.get("set-cookie"), null);
  assert.deepEqual(await response.json(), { from: "api" });
  const [seen] = received.splice(0);
  assert.deepEqual([seen.method, seen.url, seen.body], ["POST", "/api/v1/evaluate", '{"flag_key":"x"}']);
  assert.equal(seen.headers.authorization, "Bearer key");
  assert.equal(seen.headers.cookie, undefined);
});

function raw(path, headers = {}) {
  return new Promise((resolve, reject) => {
    httpRequest(base + "/", { path, headers }, (response) => resolve(response.resume().statusCode)).on("error", reject).end();
  });
}

test("reaches nothing but the API of the listed servers", async () => {
  for (const path of ["/servers/0/sign-in", "/servers/0/api/v1/../../sign-in", "/servers/0/api/v1/%2e%2e/%2e%2e/sign-in", "/servers/9/health/live", "/servers/0@example.com/health/live", "/../server.mjs", "/server.mjs"]) {
    assert.equal(await raw(path), 404, path);
  }
  assert.equal(await raw("/", { host: "attacker.example" }), 403);
  assert.deepEqual(received, []);
});

test("says when a server doesn't answer", async () => {
  const response = await fetch(`${base}/servers/1/health/live`);
  assert.equal(response.status, 502);
  assert.match((await response.json()).explorer, /doesn't answer/);
});
