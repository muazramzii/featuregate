# Architecture

FeatureGate is a modular monolith: one Rails application, one PostgreSQL database, a web process and a worker process that run the same image.

| Part | Choice |
| --- | --- |
| Language and framework | Ruby 3.4, Rails 8.1 |
| Database | PostgreSQL 17, tested on 18 as well |
| Interface | Server-rendered ERB, Turbo, Stimulus, Tailwind CSS 4, import maps |
| Sign-in and permissions | Devise, Pundit |
| Jobs, cache, live updates | Solid Queue, Solid Cache, Solid Cable, all in the same database |
| Throttling | Rack::Attack with counters in PostgreSQL |
| Tests | RSpec, Capybara with a real Chromium, json_schemer for the API description |

## Modules

```mermaid
flowchart TB
  subgraph interface[Interface]
    dashboard[Dashboard controllers and views]
    api[API controllers]
    jobs[Jobs]
  end
  subgraph domain[Services]
    workspaces[Workspaces: people, projects, segments, keys]
    flags[Flags: create, edit, kill switch, rollback]
    releases[Releases: change requests, rollouts, brake]
    evaluation[Evaluation: context, evaluator, bucketer]
    analytics[Analytics: summaries, telemetry, results]
  end
  subgraph shared[Shared]
    snapshots[Snapshots: validate, compare, describe, checksum]
    audit[Audit]
    outbox[Outbox]
    permissions[Permissions and policies]
  end
  database[(PostgreSQL)]

  dashboard --> workspaces & flags & releases & analytics
  dashboard -- tester --> evaluation
  api --> evaluation & analytics
  jobs --> releases & outbox
  releases --> flags
  flags --> snapshots & audit & outbox
  evaluation --> snapshots
  workspaces --> audit
  domain --> permissions
  domain --> database
```

| Folder | Responsibility |
| --- | --- |
| `app/services/flags` | Everything that changes a flag. `ConfigWriter` is the only code that changes what a flag serves. |
| `app/services/releases` | State machines for change requests and rollout plans, and the rule of the automatic brake |
| `app/services/evaluation` | Context parsing, the pure evaluator, stable bucketing, counters |
| `app/services/snapshots` | Validation, readable descriptions, differences and checksums of configurations |
| `app/services/workspaces` | Organizations, members, projects, segments and API keys |
| `app/services/analytics` | Reading counters, accepting telemetry and results |
| `app/policies` | Who may do what, on top of the table in `app/models/permissions.rb` |
| `app/controllers/api/v1` | The JSON API, without cookies or sessions |

Controllers parse input, call one service and choose a response. Services authorize again under the lock, because a permission or state can change between the check and the write.

## An evaluation, step by step

1. `Rack::Attack` counts the request against the key's limit.
2. The API controller refuses bodies over 256 KB and authenticates the key. The key decides the environment. Nothing in the request can choose another one.
3. `Evaluation::Context` checks the attributes: at most 50, flat, text, numbers or booleans.
4. `Evaluation::Service` loads the flags with their current versions, and the pinned segment versions, in a fixed number of queries whatever the batch size.
5. `Evaluation::Evaluator` turns snapshot and context into a decision. It has no database access, clock or random numbers, which makes it easy to test and lets the dashboard tester run the same code.
6. The result is counted in an hourly bucket. A failure to count never fails the evaluation.

Flags that don't exist, and flags of archived projects, answer with the caller's default and the reason `FLAG_NOT_FOUND`. Archived flags answer with their off variation and the reason `OFF`.

## A change, step by step

Direct edits, copies, approved requests, rollout steps, rollbacks and the kill switch all go through `Flags::ConfigWriter`:

```mermaid
sequenceDiagram
  participant P as Person or job
  participant S as Service
  participant D as PostgreSQL
  participant W as Worker
  P->>S: change, based on version 3
  S->>S: check permission
  S->>D: begin, lock the configuration row
  S->>S: is version 3 still current?
  Note over S: if not, answer 409 and save nothing
  S->>S: validate the new snapshot
  S->>D: insert version 4, move the pointer
  S->>D: close requests and plans based on version 3
  S->>D: insert audit and outbox events
  S->>D: commit
  S-->>W: enqueue the outbox job
  W->>D: claim the event, SKIP LOCKED
  W->>W: drop cached statistics, refresh open pages
```

The order of locks is always configuration first, then the request or plan. Two people pressing buttons at the same time wait for each other instead of deadlocking.

## How a copy is put together

`Flags::EnvironmentCopy` gets two configurations of one flag and splits what differs into separate pieces: on or off, default, off variation, each rule, and the order of the rules. A piece counts as a difference if copying it alone would change the target. The page and the copy therefore use the same function and can't disagree.

The result is an ordinary snapshot. It goes to `Releases::ChangeRequestWorkflow` in production and to `Flags::ConfigWriter` elsewhere, so review, version checks and audit work as for any other change. The source isn't locked: versions never change, so it is enough to compare the version the person was looking at with the current one.

## How the brake decides

`Releases::Brake` only reads: it adds up the counters of the two variations and answers "worse", "clear" or "waiting". `Releases::RolloutWorkflow` acts on the answer. It asks under the lock of the configuration, for each scheduled check and again before each step, so a step can't slip through between a check and a stop. Several workers checking the same plan stop it once.

Stopping writes the plan, the audit event and the outbox event in one transaction. If the plan says to put everyone back, the new version comes from `Flags::ConfigWriter` like every other change. The numbers that led to the stop are stored with the plan, so they can still be read after the counters are gone. Emails and page updates follow through the outbox.

## Live updates and caching

- **Evaluations aren't cached on the server.** The authoritative version is read for each request, so a kill switch counts from the next request on.
- **Environment statistics are cached** for up to a minute. A configuration change drops them early through the outbox.
- **Open pages refresh themselves** when a flag changes. Turbo morphs the page, keeps the scroll position, and leaves an open dialog alone.
- **SDKs can keep last-known values** if you turn that on. They are used only while the API can't be reached, and only up to the age you set.

## The outbox

Work that follows a change is written to `outbox_events` in the same transaction. A job delivers it right after the commit, and a sweep every minute picks up whatever was left behind, for example by a worker that stopped in between. Failed deliveries are retried after 10 seconds, then 20, then 40, and so on. Delivery is at least once, so handlers can run twice without harm.

## Scheduled work

| Job | When | What |
| --- | --- | --- |
| `RolloutScheduleJob` | Every 30 seconds | Finds due rollout steps and running rollouts with a brake, and hands each to its own job |
| `CheckRolloutBrakeJob` | Every 30 seconds per rollout with a brake | Compares the results and stops the rollout if it got worse |
| `OutboxDispatchJob` | After each change and every minute | Delivers outbox events |
| `RetentionJob` | Daily at 3:00 UTC | Removes expired counters, receipts and delivered events |
| Solid Queue cleanup | Hourly | Removes finished jobs |

A scheduled step starts up to about 30 seconds after its time. Running it twice changes nothing: the job checks state, order, time and version again under a lock.

## Decisions and their price

**PostgreSQL for everything.** One system to run, back up and reason about, and changes, jobs and events share a transaction boundary. The price is that evaluation traffic, dashboards and jobs share one server. The first step beyond that would be local evaluation in the SDKs, not a second data store.

**Snapshots instead of normalized rules.** A version is one JSON document with everything needed to evaluate it. It can be compared, approved by checksum and restored as a whole. The price is repeated data and that the database can't check references inside the document. The validator does that, under the lock, for every write.

**Reading the current version for every evaluation.** It costs one round trip. It removes the whole question of how long a stale value may live. [testing.md](testing.md) has measurements.

**The application reports results, FeatureGate doesn't collect them.** Reading metrics from a monitoring system would need credentials, a query language and a guess about which numbers belong to which variation. The application knows exactly which variation it served and whether that worked. The price is a line of code at the place that matters, and a brake that is blind to everything else.

**Approval compares versions, not only states.** Any change to a flag closes requests and plans made for the previous version. People sometimes have to submit again, and nobody ever approves something different from what goes live.
