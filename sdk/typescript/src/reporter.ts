import { FeatureGateError, Unavailable, type Transport } from "./transport.js";

const MAX_ENTRIES = 500;
const MAX_COUNT = 1_000_000;
const TIMEOUT_MS = 5000;
/**
 * The API counts results when they arrive. After an outage, old ones would be
 * held against whatever is being rolled out by then.
 */
const MAX_AGE_MS = 60_000;

interface Outcome {
  flag_key: string;
  variation_key: string;
  ok: number;
  errors: number;
}

interface Report {
  body: { report_id: string; outcomes: Outcome[] };
  createdAt: number;
}

/** Counts how often each variation worked or failed, and sends the totals now and then. */
export class Reporter {
  readonly #transport: Transport;
  readonly #intervalMs: number;
  readonly #onProblem: (problem: unknown) => void;
  readonly #counts = new Map<string, Outcome>();
  #report: Report | undefined;
  #timer: NodeJS.Timeout | undefined;
  #sending: Promise<boolean> = Promise.resolve(true);

  constructor(transport: Transport, intervalMs: number, onProblem: (problem: unknown) => void) {
    if (!(intervalMs > 0)) throw new TypeError("reportIntervalMs must be positive");
    this.#transport = transport;
    this.#intervalMs = intervalMs;
    this.#onProblem = onProblem;
  }

  record(flagKey: string, variationKey: string, ok: boolean): void {
    const id = JSON.stringify([flagKey, variationKey]);
    const outcome = this.#counts.get(id) ?? { flag_key: flagKey, variation_key: variationKey, ok: 0, errors: 0 };
    const field = ok ? "ok" : "errors";
    outcome[field] = Math.min(outcome[field] + 1, MAX_COUNT);
    this.#counts.set(id, outcome);
    this.#schedule();
  }

  /** Sends everything that was counted so far. Resolves to true if the API took all of it. */
  flush(): Promise<boolean> {
    clearTimeout(this.#timer);
    this.#timer = undefined;
    this.#sending = this.#sending.then(() => this.#deliver());
    return this.#sending;
  }

  // The timer doesn't keep the process alive.
  #schedule(): void {
    this.#timer ??= setTimeout(() => void this.flush(), this.#intervalMs).unref();
  }

  // A report that may have arrived is sent again under the same id, which the
  // API counts once.
  async #deliver(): Promise<boolean> {
    try {
      while ((this.#report ??= this.#next())) {
        const { rejected } = await this.#transport.post("outcomes", this.#report.body, TIMEOUT_MS);
        this.#report = undefined;
        if (typeof rejected === "number" && rejected > 0) this.#onProblem(new FeatureGateError(`the API doesn't know ${rejected} of the reported flags or variations`));
      }
      return true;
    } catch (error) {
      const keep = error instanceof Unavailable && this.#report && performance.now() - this.#report.createdAt < MAX_AGE_MS;
      if (!keep) this.#report = undefined;
      if (this.#report || this.#counts.size > 0) this.#schedule();
      this.#onProblem(error);
      return false;
    }
  }

  #next(): Report | undefined {
    const entries = [...this.#counts].slice(0, MAX_ENTRIES);
    if (entries.length === 0) return undefined;
    for (const [id] of entries) this.#counts.delete(id);
    return { body: { report_id: crypto.randomUUID(), outcomes: entries.map(([, outcome]) => outcome) }, createdAt: performance.now() };
  }
}
