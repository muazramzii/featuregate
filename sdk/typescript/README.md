# FeatureGate for TypeScript and Node

Server-side client for the FeatureGate evaluation API. Node 20.10 or newer, no runtime dependencies.

Don't use it in a web page or a mobile app: a key can evaluate every flag in its environment.

The package isn't published to npm. Build it and install it from this repository:

```sh
npm --prefix sdk/typescript ci
npm install ./sdk/typescript
```

```ts
import { FeatureGateClient } from "@featuregate/server-sdk";

const client = new FeatureGateClient({
  apiKey: process.env.FEATUREGATE_API_KEY!,
  baseUrl: "https://flags.example.com",
});
const context = { targeting_key: user.id, plan: user.plan };

await client.boolean("new-checkout", context, false);
await client.string("checkout-button", context, "control");
await client.number("free-shipping-from", context, 100);
await client.json("search-ranking", context, { algorithm: "keyword" });

const result = await client.evaluate("new-checkout", context, false);
// { value: true, variationKey: "on", reason: "ROLLOUT", version: 3, source: "api" }

// One request per 100 flags. Resolves to an object keyed by flag.
await client.evaluateAll({ "new-checkout": false, "checkout-button": "control" }, context);
```

## Report results

The automatic brake of a rollout compares how often each variation fails. Tell it what happened:

```ts
const served = await client.evaluate("new-checkout", context, false);
const ok = served.value ? await newCheckout() : await oldCheckout();
client.record("new-checkout", served, { ok });

await client.close(); // before the process ends: sends what is left
```

- Record both variations. Without the old one there is nothing to compare with.
- Record what the flag can break, such as a failed payment. A customer who types a wrong card number isn't a failure of your code.
- `record` only counts. A timer sends the totals every `reportIntervalMs`, and it doesn't keep the process alive.
- Nothing is recorded when you got your own default, because then nobody knows which variation it was.
- `flush` sends at once and resolves to `true` if the API took everything. If the API can't be reached, a report is tried again for a minute and then dropped with a warning.
- The key needs the `events` scope.

## Settings

| Setting | Default | Meaning |
| --- | --- | --- |
| `timeoutMs` | `1000` | Time for one evaluation, including its retry |
| `retries` | `1` | Extra attempts after connection problems, 429 and 5xx answers |
| `lastKnownTtlMs` | off | How long to keep using the last answer while the API can't be reached |
| `reportIntervalMs` | `10000` | Time between two reports of recorded results |
| `logger` | none | Receives a warning when a fallback is used or results can't be reported, at most one per kind of problem every 30 seconds |
| `allowHttp` | `false` | Permits plain http to hosts other than this machine |

## When something goes wrong

- Only the constructor throws. An evaluation always resolves.
- If the API can't answer in time, or answers with something unusable, you get your default with the reason `ERROR`.
- A flag of another type also gives you your default, so `boolean` never resolves to a string. `json<T>` checks that the value is an object or array, not that it has the shape of `T`.
- With `lastKnownTtlMs`, an outage gives you the last answer for the same flag and context instead. That also delays a kill switch by up to the same time during the outage. The client keeps at most 1,000 answers, in memory only.
- Redirects are never followed, so the key only goes to the address you configured.
- Keys, contexts and flag values are never logged.

## Tests

```sh
npm --prefix sdk/typescript test
```

Set `FEATUREGATE_API_KEY`, and `FEATUREGATE_BASE_URL` if it isn't `http://127.0.0.1:3000`, to include the tests that need a running FeatureGate. Both SDKs run the cases in [sdk/contract/cases.json](../contract/cases.json).
