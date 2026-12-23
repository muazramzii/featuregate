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
| `bin/test` | 227 examples, 0 failures, about 2.5 minutes with 7 processes |
| `rubocop` | 204 files, no offenses |
| `brakeman` | 0 warnings, 0 errors |
| `bundler-audit`, `importmap audit`, `npm audit` | No known vulnerable packages on that day |
| Ruby SDK | 28 tests and 5 integration tests, 0 failures |
| TypeScript SDK | 30 tests including 4 integration tests, 0 failures |
| `script/smoke_test` | 19 checks passed |

The same checks run in GitHub Actions on each push, see `.github/workflows/ci.yml`. CI uses throwaway credentials only.

## What the specs cover

| Folder | Covers |
| --- | --- |
| `spec/services` | Every operator, missing attributes, rule order, fixed hash vectors, 0% and 100%, stable cohorts, invalid weights, pinned segments, release state machines, workspace rules |
| `spec/database` | Unique rules, composite foreign keys, append-only history, frozen proposals, refused self-approval, all written past the models with SQL |
| `spec/concurrency` | Real parallel connections: competing edits, two people applying, duplicate job delivery, kill switch against rollout step, two owners demoting each other, counters, outbox |
| `spec/policies` | Every role against every action |
| `spec/requests` | Sign-in, permissions, tenant isolation for every route, CSRF, script injection, secrets in pages and logs, the API and its throttling, every page of the demo workspace for all six roles |
| `spec/requests/api/openapi_spec.rb` | Real API answers checked against `docs/api/openapi.yaml` |
| `spec/jobs` | Retries, late and repeated jobs, recovery of the outbox |
| `spec/system` | Real Chromium: sign-up to first flag, invitation, typed variations, targeting editor, approval by a second person, rollout, kill switch, rollback, live updates, keyboard use, both themes with measured contrast, phone layout |

The bucketing vectors in `spec/fixtures/bucketing_vectors.json` come from a separate JavaScript implementation (`script/generate_bucketing_vectors.mjs`). If the Ruby code ever hashed differently, customers would silently switch groups, and this is the test that would notice.

Both SDKs run `sdk/contract/cases.json`, 15 cases of answers, errors, timeouts and malformed bodies with the result each SDK has to return.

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

## Screenshots

`script/screenshots.rb` signs in to a running demo workspace with a real browser and writes the pictures in `docs/screenshots`. Reset the demo data first, so they match:

```sh
docker compose stop web worker
docker compose run --rm web bin/rails db:reset
docker compose up -d web worker
docker compose exec -e SCREENSHOT_DIR=/tmp/shots web bundle exec ruby script/screenshots.rb
docker compose cp web:/tmp/shots/. docs/screenshots
```
