import { createServer, type IncomingHttpHeaders } from "node:http";
import type { AddressInfo } from "node:net";
import type { TestContext } from "node:test";
import { FeatureGateClient, type ClientOptions } from "../src/index.js";

export interface Answer {
  status?: number;
  body?: unknown;
  raw?: string;
  headers?: Record<string, string>;
  delayMs?: number;
  hangUp?: boolean;
}

export interface Received {
  method: string | undefined;
  url: string | undefined;
  headers: IncomingHttpHeaders;
  body: { flags: unknown[]; [key: string]: unknown };
}

export const KEY = "fgk_test_not-a-real-key";
export const ON: Answer = { status: 200, body: { value: true, variation_key: "on", reason: "DEFAULT", version: 1 } };
export const DOWN: Answer = { status: 503, body: {} };
export const ACCEPTED: Answer = { status: 202, body: { accepted: 1, rejected: 0, duplicate: false } };

/** A real HTTP server on a free port that gives prepared answers in order, and a client for it. */
export async function start(t: TestContext, answers: Answer[], options: Partial<ClientOptions> = {}) {
  const requests: Received[] = [];
  const queue = [...answers];
  const server = createServer((request, response) => {
    let text = "";
    request.on("data", (chunk) => (text += chunk)).on("end", () => {
      requests.push({ method: request.method, url: request.url, headers: request.headers, body: JSON.parse(text) });
      const answer = (queue.length > 1 ? queue.shift() : queue[0])!;
      if (answer.hangUp) return void request.socket.destroy();
      setTimeout(() => {
        response.writeHead(answer.status ?? 200, { "Content-Type": "application/json", ...answer.headers });
        response.end(answer.raw ?? JSON.stringify(answer.body));
      }, answer.delayMs ?? 0);
    });
  });
  await new Promise<void>((resolve) => server.listen(0, "127.0.0.1", resolve));
  t.after(() => {
    server.closeAllConnections();
    server.close();
  });
  const baseUrl = `http://127.0.0.1:${(server.address() as AddressInfo).port}`;
  return { client: new FeatureGateClient({ apiKey: KEY, baseUrl, ...options }), requests, server, baseUrl };
}
