import { createServer } from "node:http";
import { readFile } from "node:fs/promises";
import { fileURLToPath, pathToFileURL } from "node:url";

const file = (path) => fileURLToPath(new URL(path, import.meta.url));
const FILES = {
  "/": [file("index.html"), "text/html; charset=utf-8"],
  "/page.js": [file("page.js"), "text/javascript; charset=utf-8"],
  "/openapi.yaml": [file("../openapi.yaml"), "application/yaml; charset=utf-8"],
  "/swagger-ui.css": [file("node_modules/swagger-ui-dist/swagger-ui.css"), "text/css; charset=utf-8"],
  "/swagger-ui-bundle.js": [file("node_modules/swagger-ui-dist/swagger-ui-bundle.js"), "text/javascript; charset=utf-8"],
  "/favicon.png": [file("node_modules/swagger-ui-dist/favicon-32x32.png"), "image/png"]
};
const PAGE_HEADERS = {
  "cache-control": "no-store",
  "content-security-policy": "default-src 'self'; img-src 'self' data:; style-src 'self' 'unsafe-inline'; frame-ancestors 'none'",
  "x-content-type-options": "nosniff"
};
const PASSED_ON = ["authorization", "content-type"];
const PASSED_BACK = ["content-type", "x-request-id", "retry-after", "www-authenticate"];
const MAX_BODY_BYTES = 1024 * 1024;
const TIMEOUT_MS = 15_000;

export function serverUrls(yaml) {
  const block = yaml.match(/^servers:\r?\n((?:[ \t].*\r?\n)+)/m)?.[1] ?? "";
  return [...block.matchAll(/^\s*- url: (\S+)/gm)].map((match) => match[1].replace(/\/$/, ""));
}

async function readBody(request) {
  const chunks = [];
  let size = 0;
  for await (const chunk of request) {
    size += chunk.length;
    if (size > MAX_BODY_BYTES) return null;
    chunks.push(chunk);
  }
  return Buffer.concat(chunks);
}

function answer(response, status, message) {
  response.writeHead(status, { ...PAGE_HEADERS, "content-type": "application/json" });
  response.end(JSON.stringify({ explorer: message }));
}

// Only the servers named in openapi.yaml, and only their API and health paths.
async function forward(request, response, servers) {
  const [, index, path] = request.url.match(/^\/servers\/(\d+)(\/.*)$/) ?? [];
  const server = servers[index];
  const target = server && new URL(server + path);
  if (!target || !/^\/(api\/v1|health)\//.test(target.pathname)) return answer(response, 404, "Not an address of the API.");

  const body = await readBody(request);
  if (body === null) return answer(response, 413, "The body is larger than 1 MB.");

  const headers = Object.fromEntries(PASSED_ON.filter((name) => request.headers[name]).map((name) => [name, request.headers[name]]));
  let result, content;
  try {
    result = await fetch(target, { method: request.method, headers, body: body.length ? body : undefined, redirect: "manual", signal: AbortSignal.timeout(TIMEOUT_MS) });
    content = Buffer.from(await result.arrayBuffer());
  } catch {
    return answer(response, 502, `${server} doesn't answer. Is it running? You can pick another one under Servers.`);
  }
  const back = Object.fromEntries(PASSED_BACK.filter((name) => result.headers.has(name)).map((name) => [name, result.headers.get(name)]));
  response.writeHead(result.status, { "cache-control": "no-store", ...back });
  response.end(content);
}

export function createExplorer(servers) {
  return createServer(async (request, response) => {
    // Another site could point its own name at this computer. Answer to localhost only.
    if (!/^(localhost|127\.0\.0\.1)(:\d+)?$/.test(request.headers.host ?? "")) return answer(response, 403, "Open this page as localhost.");
    if (request.url.startsWith("/servers/")) {
      return forward(request, response, servers).catch(() => (response.headersSent ? response.destroy() : answer(response, 500, "The request could not be forwarded.")));
    }
    if (request.url === "/servers.json") {
      response.writeHead(200, { ...PAGE_HEADERS, "content-type": "application/json" });
      return response.end(JSON.stringify(servers));
    }
    const [path, type] = FILES[request.url.split("?")[0]] ?? [];
    if (!path) return answer(response, 404, "No such page.");
    try {
      const content = await readFile(path);
      response.writeHead(200, { ...PAGE_HEADERS, "content-type": type });
      response.end(content);
    } catch {
      answer(response, 500, "Swagger UI isn't installed. Run: npm --prefix docs/api/explorer ci");
    }
  });
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  const port = Number(process.env.PORT ?? 4100);
  const servers = serverUrls(await readFile(FILES["/openapi.yaml"][0], "utf8"));
  createExplorer(servers)
    .on("error", (error) => {
      console.error(error.code === "EADDRINUSE" ? `Port ${port} is taken. Set PORT to another number.` : error.message);
      process.exit(1);
    })
    .listen(port, "127.0.0.1", () => console.log(`API explorer: http://localhost:${port}`));
}
