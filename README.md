# FeatureGate

FeatureGate is a self-hosted service for feature flags and controlled releases, built with Ruby on Rails and PostgreSQL. Teams turn features on for chosen customers, raise a release step by step, review every production change, and switch a feature off again without deploying.

![Production overview with open reviews and evaluation traffic](docs/screenshots/01-dashboard.png)

## The problem

Deploying code and releasing a feature are often the same event. A bad release then means a rollback of everything that shipped with it, and nobody can say who changed what for whom.

FeatureGate separates the two:

- **Code ships switched off.** The application asks FeatureGate which variation a customer gets.
- **Releases grow in steps.** 10%, then 50%, then everyone, and a customer who has the feature keeps it.
- **A bad release stops itself.** If the new code fails more often than the old, the rollout stops before the next step.
- **Production has two pairs of eyes.** One person proposes, another approves exactly that configuration.
- **There is a way out.** A kill switch turns a flag off for the next request, and any earlier version can be brought back.

## Features

| Area | What works |
| --- | --- |
| Flags | Boolean, text, number and JSON flags with immutable variations, tags, owners, archive and restore |
| Environments | Development, staging and production per project, each with its own configuration and keys |
| Targeting | Ordered rules with typed conditions, reusable versioned segments, percentage splits, a tester that explains each decision |
| Releases | Change requests with exact differences, second-person approval, copying from staging to production, scheduled or manual rollout steps |
| Safety | Automatic brake for rollouts, kill switch with a mandatory reason, rollback as a new version, stale changes refused with HTTP 409 |
| API and SDKs | Single and batch evaluation, deduplicated telemetry and results, Ruby and TypeScript server SDKs, OpenAPI description |
| Insight | Evaluations per hour, variation and reason, configuration changes marked on a flag's chart, flags that may be finished, searchable audit log |
| Workspaces | Six roles, invitations, several workspaces per account, scoped and rotatable API keys |
| Interface | Light and dark themes, phone layout, keyboard operation, live updates of open pages |

## Screenshots

These are captures of the running application with the demo workspace. Its people, flags and traffic are made up, and the charts say so. `script/screenshots.rb` takes them.

| | |
| --- | --- |
| ![List of feature flags with their state in every environment](docs/screenshots/02-flags.png) Flags and their state in each environment | ![Targeting rules with a tested sample context](docs/screenshots/03-targeting.png) Targeting, with a tested context |
| ![Rollout plan with three steps, the first one done](docs/screenshots/04-rollout.png) A rollout in three steps | ![Production change request with its exact differences](docs/screenshots/05-approval.png) Approving a production change |
| ![Analytics for the production environment](docs/screenshots/06-analytics.png) Analytics | ![Audit log with filters](docs/screenshots/07-audit.png) Audit log |
| ![A flag in the dark theme](docs/screenshots/08-dark-mode.png) Dark theme | <img src="docs/screenshots/09-mobile.png" alt="A flag on a phone" width="260"> Phone layout |

## Quick start

You need Docker with Compose. Nothing else is installed on your computer.

```sh
git clone https://github.com/muazramzii/featuregate.git
cd featuregate
docker compose up --build
```

Open http://localhost:3000 when the `web` service is healthy. The first start builds the image, creates the database and loads the demo workspace. Set `FEATUREGATE_PORT` if port 3000 is taken, and run with `--build` again after `Gemfile` changes.

### Demo accounts

They exist in development only. All of them use the password `meranti-demo-only`.

| Email | Role | Good for trying |
| --- | --- | --- |
| `priya@meranti.example` | Developer | Editing staging, proposing production changes |
| `meilin@meranti.example` | Release manager | Approving them, running rollouts, the kill switch |
| `aisyah@meranti.example` | Owner | Workspace settings and retention |
| `daniel@meranti.example` | Admin | Members, projects and API keys |
| `hafiz@meranti.example` | QA | Editing staging only |
| `tom@meranti.example` | Viewer | Reading only |

To see the whole release flow, sign in as Priya, open `express-shipping` in staging and press **Copy to Production**. Then sign in as Mei Lin in a private window and approve the request under **Releases**.

## Use it from an application

Create a key under **API Keys**, or get a seven-day staging key for the demo workspace:

```sh
docker compose exec web bin/rails demo:key
```

```sh
curl http://localhost:3000/api/v1/evaluate \
  -H "Authorization: Bearer $FEATUREGATE_API_KEY" \
  -H "Content-Type: application/json" \
  -d '{"flag_key":"new-checkout","context":{"targeting_key":"customer-42","plan":"pro"},"default":false}'
```

```json
{"value":true,"variation_key":"on","reason":"DEFAULT","version":2}
```

The key decides the environment. The answer says what to serve, why, and from which version.

**Ruby** ([guide](sdk/ruby/README.md))

```ruby
client = FeatureGate::Client.new(api_key: ENV.fetch("FEATUREGATE_API_KEY"), base_url: "http://127.0.0.1:3000")
client.boolean("new-checkout", default: false, context: { targeting_key: "customer-42" })
```

**TypeScript on Node** ([guide](sdk/typescript/README.md))

```ts
const client = new FeatureGateClient({ apiKey: process.env.FEATUREGATE_API_KEY!, baseUrl: "http://127.0.0.1:3000" });
await client.boolean("new-checkout", { targeting_key: "customer-42" }, false);
```

An SDK call never raises because FeatureGate is slow or down. It waits at most one second including one retry, then returns the default you passed. Both SDKs are for servers: a key can evaluate every flag in its environment, so it doesn't belong in a web page or mobile app. They pass the same [contract cases](sdk/contract/cases.json) and aren't published to a package registry.

[`examples/checkout`](examples/checkout/README.md) is a small shop page and two scripts that use them. The full API is described in [docs/api/openapi.yaml](docs/api/openapi.yaml).

## From staging to production

![The differences between staging and production, each with a checkbox](docs/screenshots/11-copy-to-production.png)

What was tested in staging doesn't have to be typed in again. **Copy to Production** lists every difference between the two environments. You tick what should go along, for example the new rule but not the one for test accounts, and the result becomes a change request that a second person approves. The request links to the exact staging version it came from.

Two things never travel by accident. Turning the flag on or off, and removing a rule that only production has, are listed but not ticked. Production also keeps its own salt, so customers inside a percentage stay on the side they are on. The rules are in [docs/workflows.md](docs/workflows.md#copying-between-environments).

## Automatic brake

![A rollout that the automatic brake stopped, with the failure rates of both variations](docs/screenshots/10-automatic-brake.png)

Your application reports whether the code behind a variation worked. The SDK counts and sends the totals in the background:

```ruby
served = client.evaluate("new-checkout", default: false, context: context)
begin
  served.value ? pay_with_new_checkout : pay_with_old_checkout
  client.record("new-checkout", served, ok: true)
rescue PaymentError
  client.record("new-checkout", served, ok: false)
  raise
end
```

FeatureGate compares the two variations about every 30 seconds and before each step. When the new one fails clearly more often, the rollout holds its percentage or puts everyone back, whichever the plan says. The people who planned and approved it get an email if mail is configured.

To watch it happen, run a made-up shop whose new feature fails for 20% of its customers. It takes about a minute:

```sh
docker compose exec web bin/rails demo:key
docker compose exec -e FEATUREGATE_API_KEY=... web ruby examples/checkout/brake.rb
```

The brake is built to be sure, not quick. In a simulation with 100 results per 30 seconds, it usually needed 2 to 6 minutes to stop a feature that fails 20% instead of 1% of the time. Of 203 healthy rollouts per setting, it stopped at most 1 by accident. With little traffic it needs much longer. The rule and all measurements are in [docs/workflows.md](docs/workflows.md#automatic-brake) and [docs/testing.md](docs/testing.md#how-well-the-brake-works).

## Architecture

```mermaid
flowchart LR
  subgraph clients[Clients]
    browser[Dashboard in a browser]
    sdk[Your servers with an SDK]
  end
  subgraph app[Rails application]
    web[Web process: Puma]
    services[Services and policies]
    evaluator[Evaluator: pure function]
    worker[Worker: Solid Queue]
  end
  db[(PostgreSQL)]

  browser -- session, CSRF --> web
  sdk -- environment key --> web
  web --> services
  web --> evaluator
  services --> db
  evaluator -. reads the current version .-> db
  worker -- due rollout steps, brake checks, outbox --> services
  worker -- live updates --> db
  db -- Solid Cable --> web
```

One Rails application, one database, two processes. Jobs, cache and live updates use PostgreSQL too, so there is no Redis to run. Controllers stay thin: services hold the transactions, policies the permissions, and one evaluator serves the API, the dashboard tester and the tests. More in [docs/architecture.md](docs/architecture.md).

## How a production change travels

```mermaid
flowchart TD
  edit[Developer edits production, or copies from staging] --> propose[Change request with a frozen copy and its checksum]
  propose --> review{A second person reviews}
  review -- rejects --> rejected[Rejected, with a note]
  review -- approves --> approved[Approved]
  approved --> apply{Still based on the current version?}
  apply -- no --> stale[Out of date, HTTP 409]
  apply -- yes --> version[New version, audit event and outbox event in one transaction]
  version --> live[The next evaluation serves it]
  live --> trouble{Trouble?}
  trouble -- kill switch --> off[Off now, reason recorded]
  trouble -- rollback --> propose
```

The full set of workflows, including staged rollouts, is in [docs/workflows.md](docs/workflows.md).

## Stable percentages

A rollout doesn't draw a random number. It hashes who is asking:

```text
bucket = SHA-256(project id, flag key, environment key, salt, targeting key) mod 10,000
```

- The same customer always lands in the same bucket, on every server and in every process.
- A boolean flag allocates `on` from bucket 0 upwards. At 10% that is buckets 0 to 999, at 50% it is 0 to 4,999, so nobody loses the feature while it grows.
- Every flag has its own salt, so the same customers aren't first for everything.
- Without a targeting key there is nothing stable to hash, and the default variation is served.

With three or more variations, changing the split can move customers between variations. Fixed test vectors from an independent implementation keep the hash from changing by accident.

## Data model

```mermaid
erDiagram
  ORGANIZATIONS ||--o{ MEMBERSHIPS : has
  USERS ||--o{ MEMBERSHIPS : joins
  ORGANIZATIONS ||--o{ INVITATIONS : sends
  ORGANIZATIONS ||--o{ PROJECTS : owns
  ORGANIZATIONS ||--o{ AUDIT_EVENTS : records
  PROJECTS ||--o{ ENVIRONMENTS : contains
  PROJECTS ||--o{ FEATURE_FLAGS : defines
  PROJECTS ||--o{ SEGMENTS : defines
  SEGMENTS ||--o{ SEGMENT_VERSIONS : versions
  FEATURE_FLAGS ||--o{ FLAG_VARIATIONS : offers
  FEATURE_FLAGS ||--o{ FLAG_CONFIGS : "is configured by"
  ENVIRONMENTS ||--o{ FLAG_CONFIGS : isolates
  FLAG_CONFIGS ||--o{ FLAG_VERSIONS : "has history"
  FLAG_CONFIGS ||--o{ CHANGE_REQUESTS : "is changed by"
  FLAG_CONFIGS ||--o{ ROLLOUT_PLANS : "is raised by"
  ROLLOUT_PLANS ||--|{ ROLLOUT_STEPS : contains
  ENVIRONMENTS ||--o{ API_KEYS : authenticates
  FLAG_CONFIGS ||--o{ EVALUATION_BUCKETS : counts
  FLAG_CONFIGS ||--o{ OUTCOME_BUCKETS : "worked or failed"
```

The database enforces the rules that matter most, not only the application:

- Composite foreign keys make it impossible to attach a flag to an environment of another project, or a configuration to another configuration's version.
- Triggers refuse updates and deletes of flag versions, segment versions and audit events.
- A check constraint refuses a reviewer who is also the requester.
- Partial unique indexes allow one open rollout per flag and environment, and one open invitation per address.

Every configuration change runs in one transaction: lock the configuration, compare the expected version, validate, append the version, move the pointer, close work based on the old version, write the audit and outbox events. If any part fails, nothing is saved. Columns, constraints and retention are in [docs/database.md](docs/database.md).

## Security

- Every record is looked up through the workspace in the URL. Someone else's record is a 404, a missing permission is a 403.
- Production changes need a second person. The database refuses self-approval as well.
- API keys have 256 random bits, are shown once and stored as a keyed digest.
- Contexts sent for evaluation are never stored or logged. Analytics keep counts only.
- Strict content security policy, CSRF protection, throttling, account lockout, request size limits, non-root container.

Brakeman and dependency audits run in CI. That finds known problems and doesn't prove there are none. Threats, permission table and accepted risks are in [docs/security.md](docs/security.md).

## Tests

```sh
docker compose exec web bin/test                 # everything, in parallel
docker compose exec web bin/test spec/requests   # one part
docker compose exec web bundle exec rubocop
docker compose exec web bundle exec brakeman
```

The suite covers the evaluator, database constraints, concurrent edits, permissions for every role, tenant isolation, the API contract, and the main workflows in a real browser in both themes and on a phone. Results, SDK tests and a benchmark with its limits are in [docs/testing.md](docs/testing.md).

## Deployment

`compose.production.yaml` runs the production image, a worker and PostgreSQL on one host behind your TLS proxy. [docs/deployment.md](docs/deployment.md) covers settings, secrets, migrations, backup and restore, rollback and monitoring.

## Design decisions

| Decision | Why | Cost |
| --- | --- | --- |
| Each evaluation reads the current version from PostgreSQL | The kill switch works on the next request with nothing to invalidate | A database round trip per request, and evaluation needs the database |
| Whole configurations are stored as immutable snapshots | Review, rollback and history are exact and easy to explain | Some repeated JSON |
| Rules pin a segment version | Editing a segment can't change production behind a reviewer's back | Each flag has to pick up a new segment version |
| Jobs, cache and live updates use PostgreSQL | One system to run, back up and monitor | Less headroom than a separate broker |
| An outbox next to the change | A notification can't be lost between commit and queue | Handlers have to tolerate a repeated delivery |
| The brake asks for a large and certain difference | It compares every 30 seconds, and a looser rule stopped healthy rollouts by accident | Small increases, and problems with little traffic, take long to notice or stay unnoticed |
| Counters don't wait for the disk | Evaluations answer sooner | A database crash can lose the last moments of counts |
| Admins can't approve production changes | Managing people and releasing software stay separate duties | Releasing to production always takes two people |

## Limitations

- The automatic brake knows only what your application reports. It doesn't watch latency or revenue, and it stops watching once the last step has run.
- SDKs ask the server for each evaluation. There is no streaming and no local rule evaluation. An optional last-known cache can serve an older value while the API can't be reached.
- The SDKs send results only when your code records them, and no evaluation events. The events endpoint is there for applications that want it.
- There is no management API: flags are changed in the dashboard.
- Copying between environments works for one flag at a time.
- One PostgreSQL server and one region. High availability is the operator's job.
- The audit log can't be edited through the application, but someone with administrator access to the database can still change it.
- No single sign-on and no two-factor sign-in yet.

## Roadmap

1. Local evaluation in the SDKs, with streamed configuration
2. Two-factor sign-in and single sign-on
3. A management API with its own credentials
4. Webhooks with an allow list of destinations
5. Audit log export

## Documentation

- [Architecture](docs/architecture.md)
- [Database](docs/database.md)
- [Workflows and business rules](docs/workflows.md)
- [API description (OpenAPI)](docs/api/openapi.yaml)
- [Security](docs/security.md)
- [Testing](docs/testing.md)
- [Deployment](docs/deployment.md)
