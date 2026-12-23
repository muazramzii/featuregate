# FeatureGate for Ruby

Server-side client for the FeatureGate evaluation API. Ruby 3.2 or newer, no other gems needed.

The gem isn't published to RubyGems. Install it from this repository:

```ruby
gem "featuregate-sdk", path: "sdk/ruby"
```

```ruby
client = FeatureGate::Client.new(
  api_key: ENV.fetch("FEATUREGATE_API_KEY"),
  base_url: "https://flags.example.com"
)
context = { targeting_key: user.id.to_s, plan: user.plan }

client.boolean("new-checkout", default: false, context: context)
client.string("checkout-button", default: "control", context: context)
client.number("free-shipping-from", default: 100, context: context)
client.json("search-ranking", default: {}, context: context)

result = client.evaluate("new-checkout", default: false, context: context)
result.value          # true
result.variation_key  # "on"
result.reason         # "ROLLOUT"
result.version        # 3
result.source         # :api, :last_known or :default

# One request per 100 flags. Returns { key => Result }.
client.evaluate_all({ "new-checkout" => false, "checkout-button" => "control" }, context: context)
```

Create one client when your application starts and share it between threads.

## Report results

The automatic brake of a rollout compares how often each variation fails. Tell it what happened:

```ruby
served = client.evaluate("new-checkout", default: false, context: context)
ok = served.value ? new_checkout : old_checkout
client.record("new-checkout", served, ok: ok)

at_exit { client.close } # sends what is left
```

- Record both variations. Without the old one there is nothing to compare with.
- Record what the flag can break, such as a failed payment. A customer who types a wrong card number isn't a failure of your code.
- `record` only counts. A background thread sends the totals every `report_interval` seconds, so your request doesn't wait.
- Nothing is recorded when you got your own default, because then nobody knows which variation it was.
- `flush` sends at once and returns `true` if the API took everything. If the API can't be reached, a report is tried again for a minute and then dropped with a warning.
- After a fork, each process reports its own results.
- The key needs the `events` scope.

## Settings

| Setting | Default | Meaning |
| --- | --- | --- |
| `timeout` | `1.0` | Seconds for one evaluation, including its retry |
| `retries` | `1` | Extra attempts after connection problems, 429 and 5xx answers |
| `last_known_ttl` | off | Seconds to keep using the last answer while the API can't be reached |
| `report_interval` | `10` | Seconds between two reports of recorded results |
| `logger` | none | Receives a warning when a fallback is used or results can't be reported, at most one per kind of problem every 30 seconds |
| `allow_http` | `false` | Permits plain http to hosts other than this machine |

## When something goes wrong

- Only the constructor raises. An evaluation always returns a value.
- If the API can't answer in time, or answers with something unusable, you get your default with the reason `ERROR`.
- A flag of another type also gives you your default, so `boolean` never returns a string.
- With `last_known_ttl`, an outage gives you the last answer for the same flag and context instead. That also delays a kill switch by up to the same time during the outage. The client keeps at most 1,000 answers, in memory only.
- Redirects are never followed, so the key only goes to the address you configured.
- Keys, contexts and flag values are never logged.

## Tests

```sh
ruby sdk/ruby/test/client_test.rb        # against a local test server
FEATUREGATE_API_KEY=... ruby sdk/ruby/test/integration_test.rb   # against a running FeatureGate
```

Both SDKs run the cases in [sdk/contract/cases.json](../contract/cases.json).
