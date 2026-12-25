# FeatureGate

FeatureGate is a self-hosted service for feature flags and controlled releases, built with Ruby on Rails and PostgreSQL. Teams turn features on for chosen customers, raise a release step by step, review every production change, and switch a feature off again without deploying.

![Production overview with open reviews and evaluation traffic](docs/screenshots/01-dashboard.png)

A public demo runs at [featuregate.kisahkitadigital.com](https://featuregate.kisahkitadigital.com). Its sign-in page lists six [demo accounts](#demo-accounts), each with a button that signs you in to the workspace in the pictures below. You can also sign up and get an empty workspace of your own. To run everything on your computer, go to the [quick start](#quick-start).

## Contents

- [The problem](#the-problem)
- [Objectives](#objectives)
- [Who it helps](#who-it-helps)
- [Case study: a new checkout](#case-study-a-new-checkout)
- [Modules](#modules): [accounts and workspaces](#accounts-and-workspaces), [flags](#flags), [releases](#releases), [insight](#insight), [integration](#integration), [themes and phones](#themes-and-phones)
- [Quick start](#quick-start)
- [Use it from an application](#use-it-from-an-application)
- [Architecture](#architecture)
- [How a production change travels](#how-a-production-change-travels)
- [Stable percentages](#stable-percentages)
- [Data model](#data-model)
- [Security](#security)
- [Tests](#tests)
- [Deployment](#deployment)
- [Design decisions](#design-decisions)
- [Limitations](#limitations)
- [Roadmap](#roadmap)
- [Documentation](#documentation)

## The problem

Deploying code and releasing a feature are often the same event. A bad release then means a rollback of everything that shipped with it, and nobody can say who changed what for whom.

FeatureGate separates the two. Code ships switched off, and the application asks FeatureGate which variation a customer gets. From then on, who sees the feature is a setting that people can raise, review and take back.

## Objectives

| Objective | How FeatureGate meets it | How that is checked |
| --- | --- | --- |
| Release a feature without deploying | The application asks for the flag's value on each request | API tests against the published description, and two SDKs tested against a running server |
| Let few customers meet a fault first | Rollouts in up to ten steps. A customer who has the feature keeps it. | 10,000 customers followed through a rollout, none lost it |
| Stop a bad release without waiting for a person | The automatic brake compares failure rates about every 30 seconds | CI breaks a feature on purpose and waits for its rollout to stop |
| Keep one person from changing production alone | A second person approves exactly the configuration that goes live | The database refuses self-approval, tested with SQL that goes around the application |
| Take a feature back at once | A kill switch, and rollback to any earlier version | The next request gets the off variation, 10 times out of 10 |
| Know who changed what, when and why | Versions and audit events that can't be edited | Database triggers refuse updates and deletes, and tests try both |
| Never take an application down with it | The SDKs return the default from your code when FeatureGate is slow or away | Measured with a server that refuses connections and one that never answers |

## Who it helps

| Who | The trouble without it | What they do with FeatureGate |
| --- | --- | --- |
| Developers | Unfinished work waits in long-lived branches, or goes live with the next deploy | Merge it switched off, try it in staging, then propose it for production |
| Testers | Seeing a feature as one kind of customer means building that customer | Type in a sample customer and read which rule decides, and why |
| Release managers | A release is all or nothing | See the exact difference, approve it, raise it from 10% to 50% to everyone, or stop it |
| Whoever is on call | Undoing a feature means deploying again under pressure | Press the kill switch, with the release manager role, and write down why |
| Support | "Why does this customer see something else?" is a question for a developer | Look up what production serves and what changed last, with a read-only account |
| Owners | Nobody remembers who agreed to a change | Filter the audit log by person, area and date |
| Customers | Everyone gets the fault at the same time | Most of them never meet it |

A small application with one developer may not need any of this. A setting in its own configuration is simpler. FeatureGate starts to pay off when several people release to the same customers.

## Case study: a new checkout

Meranti Labs, its people and its traffic are made up. They are the demo workspace that comes with the project. The software, the pictures and the measurements below are real, and you can repeat them.

### The situation

Meranti Labs runs a web shop. Its checkout has three steps, and the team has built one that fits on a single page. If the new page loses orders, the shop loses money every minute, so nobody wants to switch every customer on the same evening. They also don't want to keep the finished code in a branch until they feel brave enough.

### What the team does

1. **Ship it switched off.** Priya, a developer, creates the flag `new-checkout`. It is off in every environment. The shop's code asks for it and gets `false`, so the deploy changes nothing for customers.
2. **Let the staff go first.** Priya adds a rule for the segment *Internal staff* and proposes it for production. Mei Lin, the release manager, reads the difference and approves it.
3. **Raise it in steps.** Priya plans 10%, 50% and 100% with an automatic brake. Mei Lin approves the plan as a whole. At 10%, the new page fails in 1.1% of its results and the old one in 1.2%, so the rollout may go on.

   ![A rollout in three steps with the failure rates of both variations](docs/screenshots/04-rollout.png)

4. **Get stopped by the brake.** Another feature, `address-autofill`, goes less well. It fails in 17.5% of 120 results while the old form fails in 1.1% of 1,080. The brake holds it at 10%, and nine out of ten customers never meet the fault.
5. **Pull the plug.** A holiday banner covers the cart button on small phones. No error rate shows that, a person does. Mei Lin presses the kill switch and writes down the reason.
6. **Look back.** Every change above is in the audit log, with who made it, when, and the reason they gave.

The shop itself only asks for values. This is the sample application from [`examples/checkout`](examples/checkout/README.md) with two customers in a button test. Each of them keeps the same button on every visit:

| Customer 1 gets the current button | Customer 6 gets the green one |
| --- | --- |
| ![Sample shop with a white Place order button](docs/screenshots/30-shop-current-button.png) | ![Sample shop with a green Place order button](docs/screenshots/31-shop-green-button.png) |

### Results

Measured on 25 December 2026 on a laptop with the development setup. The last row is from 23 December and used the production image.

| Question | Result |
| --- | --- |
| Does anyone lose the feature while it grows? | No. Of 10,000 customers, 1,042 had it at 10%, 5,006 at 50% and all at 100%. None lost it in between. |
| Does the split match the plan? | 1,000 customers asked for a 50 / 25 / 25 split and got 49.4 / 25.4 / 25.2 |
| How fast is the kill switch? | The very next request got the off variation, 10 times out of 10. From the switch to that answer took 112 ms in the middle and 310 ms at worst. |
| How fast is the brake? | It put everyone back 55 seconds after a made-up shop started to fail for 20% of the customers with the new feature |
| What if FeatureGate is down? | The Ruby SDK returned the default from the code every time, after at most 80 ms when the connection was refused and 1,003 ms when the server never answered |
| How much can it answer? | 241 evaluations a second with four web processes, half of them within 27 ms and 95% within 56 ms |

To repeat them:

```sh
docker compose exec web bin/rails runner script/case_study.rb   # customers, kill switch, outage
docker compose exec web bin/rails db:seed:replant               # reset to the demo data
```

The second command deletes everything else you created in the development database.

The split and the brake have their own scripts in [`examples/checkout`](examples/checkout/README.md), and the benchmark is described in [docs/testing.md](docs/testing.md#benchmark).

### What building it taught

- **A brake that checks all day needs a stricter rule.** The first version asked for 3 standard errors, the usual choice for a single comparison. In a simulation it stopped far too many healthy rollouts, because it compares thousands of times a day. The rule now asks for 5. The price is that small increases take longer to notice.
- **Counting can cost more than answering.** Each evaluation used to wait until its counter was on the disk. Letting only the counters skip that wait raised throughput from 159 to 241 requests a second.

### What it doesn't prove

No company has used FeatureGate for a real release yet. The traffic is simulated, the numbers come from one laptop, and the brake sees only what an application reports. How it behaves with your traffic is something you have to measure.

## Modules

Every picture below is a capture of the running application with the demo workspace, taken by `script/screenshots.rb`. The charts say that their traffic is simulated.

What a person may do depends on the role in the workspace. The dashboard shows only the actions that are allowed, and the server checks each one again.

| | Owner | Admin | Developer | QA | Release manager | Viewer |
| --- | --- | --- | --- | --- | --- | --- |
| See everything except secrets | Yes | Yes | Yes | Yes | Yes | Yes |
| Create flags and segments | Yes | Yes | Yes | | | |
| Change staging | Yes | Yes | Yes | Yes | | |
| Propose a production change | Yes | Yes | Yes | | Yes | |
| Approve someone else's, use the kill switch | Yes | | | | Yes | |
| Projects, members and API keys | Yes | Yes | | | | |
| Workspace settings | Yes | | | | | |

### Accounts and workspaces

#### Sign-in, sign-up and profile

| Sign in | Create an account | Your profile |
| --- | --- | --- |
| ![Sign-in form with six demo accounts below it, each with a sign-in button](docs/screenshots/12-sign-in.png) | ![Sign-up form](docs/screenshots/13-sign-up.png) | ![Profile with name, theme and password](docs/screenshots/29-profile.png) |

Whoever signs up creates a workspace and becomes its owner. One account can belong to several workspaces with a different role in each. Passwords have at least 12 characters, and ten wrong ones lock the account for 15 minutes. The profile holds the name, the theme and the password.

The list under the sign-in form is there in development and on a public demo. An ordinary installation doesn't show it.

#### Projects

![Two projects with their environments](docs/screenshots/14-projects.png)

A project is one application, for example a web shop or a mobile backend. It comes with development, staging and production, and each environment has its own configuration and its own keys. A project can be archived only when no flag is on in production.

#### Members

![Members of the workspace with their roles](docs/screenshots/26-members.png)

Owners and admins invite people by email address and choose their role. An invitation works once, for that address only, and ends after seven days. A workspace always keeps at least one owner.

#### Settings

![Workspace settings and the table of permissions](docs/screenshots/27-settings.png)

An owner decides how long the audit log and the evaluation counts are kept, and after how many days a flag counts as stale. The table of permissions on this page is the one the application checks against.

### Flags

#### Overview

The picture at the top of this page. It shows what is on in production, what waits for a decision, how many evaluations arrived, which flags may be finished, and the latest changes.

#### Flag list

![List of feature flags with their state in every environment](docs/screenshots/02-flags.png)

All flags of a project with their state in each environment, what they serve by default, their owner and the last change. The list can be filtered by text, state, lifecycle, type and tag.

#### Creating a flag

![Form for a new flag](docs/screenshots/15-new-flag.png)

A flag is boolean, text, a number or JSON. It gets a key for the code, an owner, tags and a lifecycle: temporary, permanent or deprecated. The key and the type can't be changed later, because running applications depend on them. A new flag is off everywhere.

#### Flag page

![Overview of one flag in production](docs/screenshots/16-flag.png)

What the flag serves here, in words and as a bar, next to its state in the other environments. The page says whether the last change has reached the API and the open dashboards, and it has the code to copy for Ruby and TypeScript. If someone else changes the flag, the open page updates itself.

#### Targeting

![Targeting rules with a tested sample context](docs/screenshots/03-targeting.png)

Rules are checked from top to bottom, and the first one whose conditions all match decides. Conditions compare what your application sends, such as a plan, a country or a version number, by type. Everyone else gets the default: one variation, or a percentage split.

The tester on the right takes a sample customer and shows the value, the reason and each rule that did or didn't match. It works on what is on the page, saved or not, and counts nothing. In development and staging a saved change is live immediately. In production it becomes a request.

#### Variations

![The three variations of a text flag](docs/screenshots/17-variations.png)

The values a flag can serve. A variation's key and value can't be edited, so an old version always means what it meant. One that is still served somewhere can't be removed.

#### History

![Versions of a flag in production](docs/screenshots/18-history.png)

Every change is a new version with its author, reason and exact difference. A rollback copies an earlier version into a new one, so nothing disappears from the history. In production, a rollback goes through review as well.

#### Segments

![List of segments](docs/screenshots/21-segments.png)

A segment is a named group that several flags can use, such as beta testers.

![A segment, the flags that use it and its versions](docs/screenshots/22-segment.png)

Each rule remembers the version of the segment it was set up with. Editing a segment changes no live flag. Here, `search-ranking` still uses version 1, and someone has to pick version 2 in its targeting, with review in production.

### Releases

#### Release list

![Releases that need a decision](docs/screenshots/23-releases.png)

Production changes and rollouts that need a decision, are in progress, or are closed. The number in the menu counts the first group.

#### Reviewing a change

![Production change request with its exact differences](docs/screenshots/05-approval.png)

A request holds a frozen copy of the proposed configuration with a checksum. The reviewer sees the exact difference and can test the proposal with a sample customer. The person who asked can't approve. If the flag changes in the meantime, the request is out of date and can't be applied.

#### Copying from staging to production

![The differences between staging and production, each with a checkbox](docs/screenshots/11-copy-to-production.png)

What was tested in staging doesn't have to be typed in again. **Copy to Production** lists every difference between the two environments. You tick what should go along, for example the new rule but not the one for test accounts, and the result becomes a change request that a second person approves. The request links to the exact staging version it came from.

Two things never travel by accident. Turning the flag on or off, and removing a rule that only production has, are listed but not ticked. Production also keeps its own salt, so customers inside a percentage stay on the side they are on. The rules are in [docs/workflows.md](docs/workflows.md#copying-between-environments).

#### Planning a rollout

![Form for a rollout with three steps and an automatic brake](docs/screenshots/24-plan-rollout.png)

A plan raises one variation in up to ten steps. A step with a time runs by itself, and one without a time waits for a person. In production, a second person approves the whole plan once. While it runs, its page shows each step, what is served now and the failure rates, as in the [case study](#what-the-team-does).

#### Automatic brake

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

#### Kill switch

![Kill switch dialog that asks what went wrong](docs/screenshots/20-kill-switch.png)

The only production change without a second person. An owner or release manager writes down what went wrong, and the flag is off for the next request. Open requests and rollouts for it are closed in the same transaction. Turning it on again needs a review.

### Insight

#### Analytics

![Analytics for the production environment](docs/screenshots/06-analytics.png)

How often applications ask, which flags they ask for, which reasons the answers had, and how long the server took, for 24 hours, 7 days or 30 days. FeatureGate keeps totals only. It never stores who asked or what was sent about them.

#### Analytics of one flag

![Evaluations of one flag with a line where its configuration changed](docs/screenshots/19-flag-analytics.png)

The same for a single flag, with the share of each variation. A dashed line marks the moment its configuration changed, so a jump in the numbers can be matched to a change.

#### Audit log

![Audit log with filters](docs/screenshots/07-audit.png)

Every change in the workspace, by person, area and date, with its reason and what was different before. The application can't edit an entry. An owner can purge entries older than the retention period, and the purge is recorded too.

### Integration

#### API keys

![API keys of the production environment](docs/screenshots/25-api-keys.png)

A key belongs to one environment and can evaluate flags, send results, or both. It is shown once, and the database keeps only a keyed digest. Rotating creates a new key and can leave the old one working for a while, so services can be updated one after another. Revoking takes effect on the next request.

#### Documentation in the dashboard

![The page about how evaluation works](docs/screenshots/28-documentation.png)

Quickstart, API, SDKs, how a value is chosen, and troubleshooting, next to the flags they are about.

The API, both SDKs and the sample shop are described under [Use it from an application](#use-it-from-an-application).

### Themes and phones

| Dark theme | Phone |
| --- | --- |
| ![A flag in the dark theme](docs/screenshots/08-dark-mode.png) | <img src="docs/screenshots/09-mobile.png" alt="A flag on a phone" width="260"> |

The dashboard follows the system's theme or the one chosen in the profile. The browser tests also use it by keyboard, measure the contrast in both themes and check the layout on a phone.

## Quick start

You need Docker with Compose. Nothing else is installed on your computer.

```sh
git clone https://github.com/muazramzii/featuregate.git
cd featuregate
docker compose up --build
```

Open http://localhost:3000 when the `web` service is healthy. The first start builds the image, creates the database and loads the demo workspace. Set `FEATUREGATE_PORT` if port 3000 is taken, and run with `--build` again after `Gemfile` changes.

### Demo accounts

The sign-in page lists them, with a button for each. On your computer they all use the password `meranti-demo-only`. The public demo has another password, shown on its sign-in page.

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

[`examples/checkout`](examples/checkout/README.md) is a small shop page and two scripts that use them.

| Endpoint | What it does |
| --- | --- |
| `POST /api/v1/evaluate` | Value of one flag for one customer, with the reason and the version |
| `POST /api/v1/evaluate/batch` | Up to 100 flags for one customer in one request |
| `POST /api/v1/outcomes` | Totals of what worked and what failed per variation, for the automatic brake |
| `POST /api/v1/events` | Evaluations the server couldn't see, such as those answered from an SDK's cache |
| `GET /health/live`, `GET /health/ready` | Whether the process runs, and whether it can reach the database |

Requests, answers, errors and limits are described in [docs/api/openapi.yaml](docs/api/openapi.yaml).

To read that description and try each endpoint in a browser, start Swagger UI on your computer. It needs Node 20 or later, but not Docker:

```sh
npm --prefix docs/api/explorer ci
npm --prefix docs/api/explorer start
```

Open http://localhost:4100, pick the public demo or your local FeatureGate under **Servers**, and paste a key under **Authorize**. The key stays in the page until you reload it and goes only to the server you picked. The page answers on your own computer only.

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

| Part | Built with |
| --- | --- |
| Application | Ruby 3.4, Rails 8.1 |
| Database | PostgreSQL 17, tested on 18 as well |
| Interface | Server-rendered pages, Turbo, Stimulus, Tailwind CSS 4 |
| Sign-in and permissions | Devise, Pundit |
| Jobs, cache and live updates | Solid Queue, Solid Cache, Solid Cable |
| Tests | RSpec, Capybara with a real Chromium |
| Delivery | Docker, GitHub Actions |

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

The suite covers the evaluator, database constraints, concurrent edits, permissions for every role, tenant isolation, the API contract, and the main workflows in a real browser in both themes and on a phone.

| Check | Result |
| --- | --- |
| Main suite | 308 examples, 0 failures |
| Ruby SDK | 37 tests and 5 against a running server, 0 failures |
| TypeScript SDK | 39 tests, 4 of them against a running server, 0 failures |
| Production image | 20 checks passed, including a restored backup |
| RuboCop, Brakeman, dependency audits | No offenses, no warnings, no known vulnerable packages on the day of the run |

GitHub Actions runs all of these on each push. Dates, details and a benchmark with its limits are in [docs/testing.md](docs/testing.md).

## Deployment

`compose.production.yaml` runs the production image, a worker and PostgreSQL on one host behind your TLS proxy. A host for static sites or short-lived functions isn't enough, because the web process and the worker have to keep running. With the demo workspace and little traffic, the three containers together used about 480 MB of memory.

The [public demo](https://featuregate.kisahkitadigital.com) runs the same image on Railway, as a web service, a worker and a PostgreSQL service, with Cloudflare in front. It sends no email, so password resets don't work there. Its data is made up and shared by all visitors, who see each other's changes. Members, projects and settings of the demo workspace are locked there, and so are the names and passwords of its accounts. It has no backups, so don't keep anything there that you need.

[docs/deployment.md](docs/deployment.md) covers both setups, settings, secrets, migrations, backup and restore, rollback and monitoring.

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

- The only public instance is a demo. No company has used it for a real release yet.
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
