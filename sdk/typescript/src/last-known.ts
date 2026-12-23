import { createHash } from "node:crypto";
import type { Context, Evaluation } from "./client.js";

const MAX_ENTRIES = 1_000;

/** Remembers recent answers for a limited time and in limited number. Contexts are kept only as a digest. */
export class LastKnown {
  readonly #entries = new Map<string, { evaluation: Evaluation; expiresAt: number }>();
  readonly #ttlMs: number;

  constructor(ttlMs: number) {
    this.#ttlMs = ttlMs;
  }

  store(key: string, context: Context, evaluation: Evaluation): void {
    const id = idFor(key, context);
    this.#entries.delete(id);
    if (evaluation.source !== "api") return;
    const oldest = this.#entries.keys().next();
    if (this.#entries.size >= MAX_ENTRIES && !oldest.done) this.#entries.delete(oldest.value);
    this.#entries.set(id, { evaluation, expiresAt: performance.now() + this.#ttlMs });
  }

  fetch(key: string, context: Context): Evaluation | undefined {
    const id = idFor(key, context);
    const entry = this.#entries.get(id);
    if (entry && performance.now() < entry.expiresAt) return entry.evaluation;
    this.#entries.delete(id);
    return undefined;
  }
}

function idFor(key: string, context: Context): string {
  const attributes = Object.entries(context).sort(([a], [b]) => (a < b ? -1 : 1));
  return createHash("sha256").update(JSON.stringify([key, attributes])).digest("base64");
}
