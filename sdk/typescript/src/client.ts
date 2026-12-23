import { LastKnown } from "./last-known.js";
import { Reporter } from "./reporter.js";
import { FeatureGateError, Refused, Transport, Unavailable } from "./transport.js";

export type Json = string | number | boolean | null | Json[] | { [key: string]: Json };

/** Facts about the current user or request. Values are single values, not objects or lists. */
export type Context = { targeting_key?: string } & { [attribute: string]: string | number | boolean | null | undefined };

export interface Evaluation<T = Json> {
  value: T;
  variationKey: string | null;
  /** OFF, TARGET_MATCH, SEGMENT_MATCH, ROLLOUT, DEFAULT, FLAG_NOT_FOUND, INVALID_CONTEXT or ERROR. */
  reason: string;
  version: number | null;
  /** Where the value came from. `last-known` needs `lastKnownTtlMs`. */
  source: "api" | "last-known" | "default";
}

export interface Logger {
  warn(message: string): void;
}

export interface ClientOptions {
  apiKey: string;
  baseUrl: string;
  /** Milliseconds for one evaluation, including its retry. Default 1000. */
  timeoutMs?: number;
  /** Extra attempts after connection problems, 429 and 5xx. Default 1. */
  retries?: number;
  /**
   * Milliseconds to keep using the last answer while the API is unreachable.
   * Off by default, because it also delays a kill switch by up to that long
   * during an outage.
   */
  lastKnownTtlMs?: number;
  /** Milliseconds between two reports of recorded results. Default 10000. */
  reportIntervalMs?: number;
  /** Keys, contexts and values are never logged. */
  logger?: Logger;
  /** Permits plain http to hosts other than this machine. */
  allowHttp?: boolean;
}

const BATCH_SIZE = 100;
const LOG_INTERVAL_MS = 30_000;

type Check<T extends Json> = (value: unknown) => value is T;
const isBoolean: Check<boolean> = (value) => typeof value === "boolean";
const isString: Check<string> = (value) => typeof value === "string";
const isNumber: Check<number> = (value) => typeof value === "number";
const isObject = <T extends Json>(value: unknown): value is T => typeof value === "object" && value !== null;
const isAnything: Check<Json> = (value): value is Json => value !== undefined;

/**
 * Asks FeatureGate for flag values.
 *
 * Only the constructor throws. An evaluation always resolves: to the value from
 * the API or, if that fails, to the default you passed in.
 */
export class FeatureGateClient {
  readonly #transport: Transport;
  readonly #lastKnown: LastKnown | undefined;
  readonly #reporter: Reporter;
  readonly #logger: Logger | undefined;
  readonly #loggedAt = new Map<string, number>();

  constructor(options: ClientOptions) {
    this.#transport = new Transport(options);
    this.#lastKnown = options.lastKnownTtlMs ? new LastKnown(options.lastKnownTtlMs) : undefined;
    this.#logger = options.logger;
    this.#reporter = new Reporter(this.#transport, options.reportIntervalMs ?? 10_000, (error) => this.#log(error, "results were not reported"));
  }

  async boolean(key: string, context: Context, defaultValue: boolean): Promise<boolean> {
    return (await this.#evaluate(key, context, defaultValue, isBoolean)).value;
  }

  async string(key: string, context: Context, defaultValue: string): Promise<string> {
    return (await this.#evaluate(key, context, defaultValue, isString)).value;
  }

  async number(key: string, context: Context, defaultValue: number): Promise<number> {
    return (await this.#evaluate(key, context, defaultValue, isNumber)).value;
  }

  /** The API checks that the value is an object or array, not that it has the shape of `T`. */
  async json<T extends Json>(key: string, context: Context, defaultValue: T): Promise<T> {
    return (await this.#evaluate(key, context, defaultValue, isObject<T>)).value;
  }

  /** The value together with its reason, variation and version. */
  evaluate(key: string, context: Context, defaultValue: Json): Promise<Evaluation> {
    return this.#evaluate(key, context, defaultValue, isAnything);
  }

  /** Evaluates many flags for one context. Takes and returns an object keyed by flag. */
  async evaluateAll(defaults: Record<string, Json>, context: Context): Promise<Record<string, Evaluation>> {
    const entries = Object.entries(defaults);
    const results: [string, Evaluation][] = [];
    for (let start = 0; start < entries.length; start += BATCH_SIZE) {
      const slice = entries.slice(start, start + BATCH_SIZE);
      const answers = this.#batch(slice, context);
      results.push(...(await Promise.all(slice.map(async ([key, defaultValue]): Promise<[string, Evaluation]> => {
        const find = async (): Promise<unknown> => (await answers).get(key);
        return [key, await this.#answer(key, context, defaultValue, isAnything, find)];
      }))));
    }
    return Object.fromEntries(results);
  }

  /**
   * Counts whether the code behind a flag worked, for the automatic brake of a
   * rollout. `served` is what `evaluate` returned, or a variation key. Only
   * counts, and never throws: the totals are sent in the background.
   */
  record(key: string, served: Evaluation<unknown> | string, { ok }: { ok: boolean }): void {
    const variationKey = typeof served === "string" ? served : served.variationKey;
    // Without an answer from the API, nobody knows which variation this was.
    if (variationKey !== null) this.#reporter.record(key, variationKey, ok);
  }

  /** Sends the recorded results now. Resolves to true if the API took all of them. */
  flush(): Promise<boolean> {
    return this.#reporter.flush();
  }

  /** Sends the results that are left. Call it before the process ends. */
  async close(): Promise<void> {
    await this.#reporter.flush();
  }

  async #batch(slice: [string, Json][], context: Context): Promise<Map<unknown, unknown>> {
    const flags = slice.map(([key, defaultValue]) => ({ flag_key: key, default: defaultValue }));
    const { results } = await this.#transport.post("evaluate/batch", { flags, context });
    if (!Array.isArray(results)) throw new FeatureGateError("the answer has no results");
    return new Map(results.map((item: Record<string, unknown>) => [item["flag_key"], item]));
  }

  #evaluate<T extends Json>(key: string, context: Context, defaultValue: T, check: Check<T>): Promise<Evaluation<T>> {
    const ask = (): Promise<unknown> => this.#transport.post("evaluate", { flag_key: key, context, default: defaultValue });
    return this.#answer(key, context, defaultValue, check, ask);
  }

  async #answer<T extends Json>(key: string, context: Context, defaultValue: T, check: Check<T>, ask: () => Promise<unknown>): Promise<Evaluation<T>> {
    try {
      const evaluation = parse(await ask(), defaultValue, check);
      this.#lastKnown?.store(key, context, evaluation);
      return evaluation;
    } catch (error) {
      this.#log(error);
      if (error instanceof Unavailable) {
        const remembered = this.#lastKnown?.fetch(key, context);
        if (remembered && check(remembered.value)) return { ...remembered, value: remembered.value, source: "last-known" };
      }
      const reason = (error instanceof Refused && error.reason) || "ERROR";
      return { value: defaultValue, variationKey: null, reason, version: null, source: "default" };
    }
  }

  /** At most one line per kind of problem every 30 seconds, so that an outage does not flood the log. */
  #log(error: unknown, consequence = "using the fallback value"): void {
    if (!this.#logger) return;
    const cause = error instanceof FeatureGateError ? error.message : error instanceof Error ? error.name : "an unknown error";
    const kind = `${consequence} because ${cause}`;
    const now = performance.now();
    const last = this.#loggedAt.get(kind);
    if (last !== undefined && now - last < LOG_INTERVAL_MS) return;
    this.#loggedAt.set(kind, now);
    try {
      this.#logger.warn(`FeatureGate: ${kind}`);
    } catch {
      // A broken logger must not break an evaluation.
    }
  }
}

function parse<T extends Json>(body: unknown, defaultValue: T, check: Check<T>): Evaluation<T> {
  if (!isObject<Record<string, Json>>(body)) throw new FeatureGateError("a flag is missing from the answer");
  const { value, reason, variation_key: variationKey = null, version = null } = body;
  if (typeof reason !== "string") throw new FeatureGateError("the reason is not text");
  // An unknown flag has no value of its own.
  if (variationKey === null) return { value: defaultValue, variationKey: null, reason, version: null, source: "default" };
  if (!check(value)) throw new FeatureGateError("the flag has another type");
  return { value, variationKey: String(variationKey), reason, version: typeof version === "number" ? version : null, source: "api" };
}
