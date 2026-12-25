# Testing

## Run everything

With the development containers running (`docker compose up --build`):

```sh
docker compose exec web bin/test                                    # all specs, in parallel
docker compose exec web bin/test spec/requests                      # one folder or file
docker compose exec -e TEST_PROCESSES=4 web bin/test                # fewer processes for a smaller computer
docker compose exec web bundle exec rubocop
docker compose exec web bundle exec brakeman --quiet --no-pager
docker compose exec web bundle exec bundler-audit check --update
docker compose exec web bin/importmap audit
```

Tests use their own databases, one per process. `bin/test` creates them on its first run and never touches the development data. `bundle exec rspec` works as well when you prefer one process.

SDKs, example and production image:

```sh
docker compose exec web ruby -w sdk/ruby/test/client_test.rb
npm --prefix sdk/typescript ci
npm --prefix sdk/typescript test
npm --prefix docs/api/explorer ci
npm --prefix docs/api/explorer test
bash script/smoke_test
```

Both SDKs also have integration tests that call a running FeatureGate. They are skipped without a key:

```sh
docker compose exec web bin/rails demo:key
docker compose exec -e FEATUREGATE_API_KEY=... web ruby -w sdk/ruby/test/integration_test.rb
FEATUREGATE_API_KEY=... npm --prefix sdk/typescript test
```

## Results

From 23 December 2026, on a Windows 11 laptop with Docker Desktop.

| Check | Result |
| --- | --- |
| `bin/test` | 308 examples, 0 failures, about 2 minutes in GitHub Actions on 25 December 2026 |
| `rubocop` | 230 files, no offenses |
| `brakeman` | 0 warnings, 0 errors |
| `bundler-audit`, `importmap audit`, `npm audit` | No known vulnerable packages on that day |
| Ruby SDK | 37 tests and 5 integration tests, 0 failures |
| TypeScript SDK | 39 tests including 4 integration tests, 0 failures |
| API explorer | 5 tests, 0 failures, on 25 December 2026 |
| `examples/checkout/brake.rb` | The brake stopped a feature failing 20% of the time after 51 seconds |
| `script/smoke_test` | 20 checks passed, on 25 December 2026 |

The same checks run in GitHub Actions on each push, see `.github/workflows/ci.yml`. The main suite runs there twice, on PostgreSQL 17 and on 18. CI uses throwaway credentials only.

## What the specs cover

| Folder | Covers |
| --- | --- |
| `spec/services` | Every operator, missing attributes, rule order, fixed hash vectors, 0% and 100%, stable cohorts, invalid weights, pinned segments, release state machines, copies between environments (including 300 random pairs of rule lists), the rule of the brake and what it does, workspace rules |
| `spec/database` | Unique rules, composite foreign keys, append-only history, frozen proposals, refused self-approval, all written past the models with SQL |
| `spec/concurrency` | Real parallel connections: competing edits, two people applying, duplicate job delivery, kill switch against rollout step, brake against rollout step, two owners demoting each other, counters, outbox |
| `spec/policies` | Every role against every action |
| `spec/requests` | Sign-in, permissions, tenant isolation for every route, CSRF, script injection, secrets in pages and logs, the API and its throttling, every page of the demo workspace for all six roles |
| `spec/requests/api/openapi_spec.rb` | Real API answers checked against `docs/api/openapi.yaml` |
| `spec/jobs` | Retries, late and repeated jobs, recovery of the outbox |
| `spec/system` | Real Chromium: sign-up to first flag, invitation, typed variations, targeting editor, approval by a second person, copying from staging to production, rollout, a stop by the brake on an open page, kill switch, rollback, live updates, keyboard use, both themes with measured contrast, phone layout |

The bucketing vectors in `spec/fixtures/bucketing_vectors.json` come from a separate JavaScript implementation (`script/generate_bucketing_vectors.mjs`). If the Ruby code ever hashed differently, customers would silently switch groups, and this is the test that would notice.

Both SDKs run `sdk/contract/cases.json`, 15 cases of answers, errors, timeouts and malformed bodies with the result each SDK has to return, and one example of a report.

CI also runs `examples/checkout/brake.rb` against a real server and worker, so the whole way from an application's results to a stopped rollout is tested on each push.

## How well the brake works

A brake can be wrong in two ways: it stops a healthy rollout by accident, or it notices a broken one late. `script/brake_simulation.rb` measures both with the real rule and made-up traffic:

```sh
docker compose exec web bin/rails runner script/brake_simulation.rb
```

Results from 23 December 2026 with the default settings (2 percentage points, 100 results) and 203 simulated rollouts per row. "10 + 90" means that 10 customers with the new variation and 90 with the old one report a result every 30 seconds.

**Healthy rollouts.** Both variations fail equally often, 1%, 5% or 20% of the time, during a step of 24 hours. In the 12 combinations with the traffic below and with 100 + 900, the brake stopped between 0 and 1.0% of the rollouts by accident. The highest share was 2 of 203, with 2 + 18 results and 1% failures.

**Broken rollouts.** The old variation fails 1% of the time.

| New variation fails | Results per 30 seconds | Stopped within 2 hours | Half of them within | 95% of them within |
| --- | --- | --- | --- | --- |
| 20% | 50 + 50 | 100% | 1.5 min | 2 min |
| 20% | 10 + 90 | 100% | 5.5 min | 6 min |
| 20% | 2 + 18 | 100% | 25.5 min | 29.5 min |
| 10% | 50 + 50 | 100% | 3.5 min | 5.5 min |
| 10% | 10 + 90 | 100% | 5.5 min | 8.5 min |
| 10% | 2 + 18 | 100% | 26.5 min | 38 min |
| 5% | 50 + 50 | 100% | 9.5 min | 15.5 min |
| 5% | 10 + 90 | 100% | 11 min | 30.5 min |
| 5% | 2 + 18 | 90% | 54 min | 103.5 min |

**What this means.** With little traffic, most of the time goes into collecting 100 results. A plan can ask for fewer, down to 20. The first version of the rule asked for 3 standard errors, the usual choice for a single comparison. With thousands of comparisons a day, that stopped far too many healthy rollouts, so the rule asks for 5.

**What it leaves out.** Simulated customers fail independently of each other and at a steady rate. Real failures come in bursts, and some customers retry. An outage of a shared service usually hits both variations, and then the brake rightly stays quiet.

## Benchmark

`script/benchmark.rb` measures `POST /api/v1/evaluate`. Each client keeps one connection open and sends its next request as soon as it has an answer.

```sh
docker compose exec -e FEATUREGATE_API_KEY=... -e CLIENTS=8 web ruby script/benchmark.rb
```

These numbers come from the production image, with PostgreSQL in Docker on the same laptop (12 logical processors, other programs open), one key, one flag with a percentage split, and 8 seconds per row after a warm-up:

| Web processes and threads | Clients | Requests per second | p50 | p95 |
| --- | --- | --- | --- | --- |
| 1 x 3 | 1 | 98 | 9.1 ms | 17.6 ms |
| 1 x 3 | 3 | 88 | 31.6 ms | 53.0 ms |
| 1 x 3 | 8 | 122 | 62.0 ms | 101.1 ms |
| 4 x 3 | 8 | 241 | 26.6 ms | 56.0 ms |
| 4 x 3 | 16 | 247 | 54.1 ms | 128.6 ms |

No request failed.

**What they don't say.** This is a laptop with a virtual machine between everything, short runs, no network, one key and one flag. It isn't a capacity promise. Clients wait for answers, so the numbers understate waiting under a fixed arrival rate. Three clients weren't faster than one with a single process, which shows how much the runs vary and that Ruby threads share one processor. Measure on your own servers with your own flags.

**What came out of it.** Counting each evaluation used to wait for the disk. Letting only the counters commit without waiting raised throughput with 4 processes and 8 clients from 159 to 241 requests per second and lowered p50 from 36.2 to 26.6 ms. The price is described in [database.md](database.md).

## Case study

`script/case_study.rb` measures three claims from the case study in the README against the running demo workspace: whether anyone loses a feature while its rollout grows, how long the kill switch takes, and what an application notices when FeatureGate doesn't answer. It takes about 20 seconds.

```sh
docker compose exec web bin/rails runner script/case_study.rb
docker compose exec web bin/rails db:seed:replant
```

Results from 25 December 2026, with the development setup on the same laptop:

| What | Result |
| --- | --- |
| Customers with the feature at 10%, 50% and 100%, of 10,000 | 1,042, 5,006 and 10,000 |
| Customers who lost it between two steps | 0 |
| First request after the kill switch, 10 times | Off variation each time |
| From the kill switch to that answer | Median 112 ms, slowest 310 ms |
| Ruby SDK, connection refused, 10 calls | Default from the code, after at most 80 ms |
| Ruby SDK, server that never answers, 10 calls | Default from the code, after at most 1,003 ms |

The first two rows calculate the assignment with the evaluator's own code instead of asking the API 30,000 times. Loading the demo data creates new projects, and their ids are part of the hash, so the share at 10% differs a little each time. The kill switch time starts when the change is made, not when a person moves the mouse, and it has no network in it. The second command puts the demo data back, because the script adds 20 versions to `new-checkout` in staging. It deletes everything else in the development database.

## Screenshots

`script/screenshots.rb` signs in to a running demo workspace with a real browser and writes the pictures in `docs/screenshots`. Reset the demo data first, so they match:

```sh
docker compose stop web worker
docker compose run --rm web bin/rails db:reset
docker compose up -d web worker
docker compose exec -e SCREENSHOT_DIR=/tmp/shots web bundle exec ruby script/screenshots.rb
docker compose cp web:/tmp/shots/. docs/screenshots
```

It uses one browser per person, up to four at the same time, and takes about half a minute. The two pictures of the sample shop need the shop from `examples/checkout` running as well. Pass its address, as seen from where the script runs, in `SHOP_URL`.
