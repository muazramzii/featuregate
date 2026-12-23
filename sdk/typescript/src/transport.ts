import type { ClientOptions } from "./client.js";

const LOCAL_HOSTS = new Set(["localhost", "127.0.0.1", "[::1]"]);
const MAX_RESPONSE_BYTES = 5 * 1024 * 1024;
const VERSION = "0.1.0";

export class FeatureGateError extends Error {}

/** The API could not be asked, or could not answer. `pauseMs` is how long to wait before a retry. */
export class Unavailable extends FeatureGateError {
  constructor(message: string, readonly pauseMs = 20 + Math.random() * 60) {
    super(message);
  }
}

/** The API turned the request down. Trying again would not help. */
export class Refused extends FeatureGateError {
  constructor(message: string, readonly reason?: string) {
    super(message);
  }
}

/** Sends one JSON request within a time budget that includes the retries. */
export class Transport {
  readonly #baseUrl: string;
  readonly #apiKey: string;
  readonly #timeoutMs: number;
  readonly #retries: number;

  constructor({ apiKey, baseUrl, timeoutMs = 1000, retries = 1, allowHttp = false }: ClientOptions) {
    if (typeof apiKey !== "string" || !apiKey.trim()) throw new TypeError("apiKey is missing");
    if (!(timeoutMs > 0)) throw new TypeError("timeoutMs must be positive");
    const url = new URL(baseUrl);
    if (url.protocol !== "https:" && url.protocol !== "http:") throw new TypeError("baseUrl must be an http or https URL");
    if (url.username || url.password || url.search) throw new TypeError("baseUrl must not contain a user name, a password or a query");
    if (url.protocol === "http:" && !LOCAL_HOSTS.has(url.hostname) && !allowHttp) {
      throw new TypeError("baseUrl must use https, or the API key would be sent unencrypted");
    }
    this.#baseUrl = url.href.replace(/\/+$/, "");
    this.#apiKey = apiKey;
    this.#timeoutMs = timeoutMs;
    this.#retries = retries;
  }

  async post(path: string, body: unknown, timeoutMs = this.#timeoutMs): Promise<Record<string, unknown>> {
    const payload = JSON.stringify(body);
    const deadline = performance.now() + timeoutMs;
    for (let attempt = 0; ; attempt++) {
      try {
        return await this.#send(path, payload, deadline - performance.now());
      } catch (error) {
        if (!(error instanceof Unavailable) || attempt >= this.#retries || performance.now() + error.pauseMs >= deadline) throw error;
        await new Promise((resolve) => setTimeout(resolve, error.pauseMs));
      }
    }
  }

  async #send(path: string, payload: string, remainingMs: number): Promise<Record<string, unknown>> {
    let response: Response;
    let text: string;
    try {
      response = await fetch(`${this.#baseUrl}/api/v1/${path}`, {
        method: "POST",
        headers: { Authorization: `Bearer ${this.#apiKey}`, "Content-Type": "application/json", Accept: "application/json", "User-Agent": `featuregate-node/${VERSION}` },
        body: payload,
        redirect: "manual",
        signal: AbortSignal.timeout(Math.max(1, Math.ceil(remainingMs))),
      });
      text = await read(response);
    } catch (error) {
      if (error instanceof FeatureGateError) throw error;
      const timedOut = error instanceof Error && error.name === "TimeoutError";
      throw new Unavailable(timedOut ? "the API did not answer in time" : "the API can't be reached");
    }
    if (response.status === 429 || response.status >= 500) {
      const retryAfter = response.headers.get("retry-after");
      const pause = retryAfter === null ? undefined : Number(retryAfter) * 1000;
      throw new Unavailable(`the API answered ${response.status}`, Number.isNaN(pause) ? Infinity : pause);
    }
    const parsed = parse(text);
    if (response.status !== 200 && response.status !== 202) {
      const reason = parsed?.["reason"];
      throw new Refused(`the API answered ${response.status}`, typeof reason === "string" ? reason : undefined);
    }
    if (!parsed) throw new FeatureGateError("the answer is not a JSON object");
    return parsed;
  }
}

async function read(response: Response): Promise<string> {
  const decoder = new TextDecoder();
  let text = "", size = 0;
  for await (const chunk of response.body ?? []) {
    size += chunk.byteLength;
    if (size > MAX_RESPONSE_BYTES) throw new FeatureGateError("the answer is too large");
    text += decoder.decode(chunk, { stream: true });
  }
  return text + decoder.decode();
}

function parse(text: string): Record<string, unknown> | undefined {
  try {
    const value: unknown = JSON.parse(text);
    return typeof value === "object" && value !== null && !Array.isArray(value) ? (value as Record<string, unknown>) : undefined;
  } catch {
    return undefined;
  }
}
