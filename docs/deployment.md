# Deployment

Most of this describes one host with Docker, a TLS proxy in front, and PostgreSQL in a container or elsewhere. [Railway](#railway) has its own section, and it costs money.

## First start

```sh
cp .env.example .env      # fill in the three secrets and the host name
docker compose -f compose.production.yaml up -d --build
curl http://127.0.0.1:3000/health/ready
```

Point your proxy at port 3000 on the same host. The port isn't reachable from other machines. The proxy has to keep the `Host` header, set `X-Forwarded-For`, and pass WebSocket upgrades for `/cable`, which live updates use.

Then sign up in the browser. The first person creates the first workspace. Demo data is not loaded in production unless you set `FEATUREGATE_SEED_DEMO=1` and choose a `DEMO_PASSWORD` yourself.

To see the production image without TLS on your own computer, set `FEATUREGATE_FORCE_SSL=false`. Cookies then travel unencrypted, so don't do that on a network.

## Settings

| Variable | Default | Meaning |
| --- | --- | --- |
| `DATABASE_URL` | set by Compose | PostgreSQL connection |
| `SECRET_KEY_BASE` | required | Encrypts sessions and signs links |
| `FEATUREGATE_API_KEY_PEPPER` | required | Mixed into the digest of every API key |
| `POSTGRES_PASSWORD` | required | Used by Compose to build `DATABASE_URL`. Hexadecimal only. |
| `FEATUREGATE_HOST` | `localhost` | Host name people open. Others are refused. |
| `FEATUREGATE_PORT` | `3000` | Port on the host |
| `FEATUREGATE_FORCE_SSL` | `true` | HTTPS redirects, HSTS and secure cookies |
| `FEATUREGATE_CLIENT_IP_HEADER` | none | For platforms that put the visitor's address in a header of their own, such as `X-Real-IP`. Only safe if the platform replaces whatever the visitor sent. With an ordinary proxy that sets `X-Forwarded-For`, leave it empty. |
| `FEATUREGATE_API_RATE_LIMIT` | `6000` | Requests per minute and key |
| `WEB_CONCURRENCY` | `0` | Extra web processes. `0` serves everything from one process. For more traffic, start with the number of CPU cores. |
| `RAILS_MAX_THREADS` | `3` | Threads per web process |
| `JOB_CONCURRENCY` | `1` | Worker processes |
| `DB_POOL` | follows the threads | Database connections per process |
| `RAILS_LOG_LEVEL` | `info` | Log detail |
| `SMTP_ADDRESS`, `SMTP_PORT`, `SMTP_USERNAME`, `SMTP_PASSWORD` | none, port `587` | Mail server. Without it, password resets don't work, invitation links are copied by hand, and nobody gets an email when the brake stops a rollout. |
| `MAIL_FROM` | `no-reply@featuregate.example` | Sender |
| `SOLID_QUEUE_IN_PUMA` | off | Runs jobs inside the web process, for very small installations |
| `FEATUREGATE_SEED_DEMO`, `DEMO_PASSWORD` | off | Demo workspace |
| `FEATUREGATE_PUBLIC_DEMO` | off | `1` shows the demo accounts and `DEMO_PASSWORD` to everyone on the sign-in page. See [public demo](#public-demo). |
| `DEBIAN_MIRROR` | `deb.debian.org` | Mirror used while building the image |

`JOB_CONCURRENCY`, `DB_POOL`, `RAILS_LOG_LEVEL`, `SOLID_QUEUE_IN_PUMA` and the demo variables aren't passed on by `compose.production.yaml`. Add them there if you need them.

## Public demo

With `FEATUREGATE_PUBLIC_DEMO=1`, the sign-in page lists the six demo accounts, their password and a button for each that signs in. Only use a `DEMO_PASSWORD` that you use nowhere else. The server doesn't start without one.

Visitors share these accounts, so the application refuses what would lock others out:

- The name and password of a demo account can't be changed, and wrong passwords don't lock it.
- Members, projects, workspace settings and the audit purge are locked in the demo workspace, for every role.
- Demo accounts can't create workspaces or accept invitations.

Everything else works, so visitors do change flags, segments, rollouts and API keys, and see each other's changes. Nothing resets them. To start over, load the demo data into an empty database.

An account is only listed while `DEMO_PASSWORD` opens it. If you change the variable later, the accounts keep their old password and disappear from the page.

## Railway

The [public demo](https://featuregate.kisahkitadigital.com) has Cloudflare in front and runs on Railway as three services: the `postgres` template, and `web` and `worker` from this repository's `Dockerfile`. Railway builds the last stage of the file, which is the production image.

| Setting | `web` | `worker` |
| --- | --- | --- |
| Start command | none, the image's own | `./bin/jobs start` |
| Health check | `/health/ready` | none, it has no port |
| Public address | on port 3000 | none |
| Variables | the table below | the same `DATABASE_URL`, `SECRET_KEY_BASE`, `FEATUREGATE_API_KEY_PEPPER` and `FEATUREGATE_HOST`, as references to `web` |

| Variable on `web` | Value |
| --- | --- |
| `PORT` | `3000` |
| `DATABASE_URL` | `${{Postgres.DATABASE_URL}}`, which uses the private network |
| `SECRET_KEY_BASE`, `FEATUREGATE_API_KEY_PEPPER` | two different values from `openssl rand -hex 64` |
| `FEATUREGATE_HOST` | the public domain, written out. `RAILWAY_PUBLIC_DOMAIN` kept the old name after we renamed the domain, and every request got a 403. Other addresses, such as the one Railway generates, are refused. |
| `FEATUREGATE_CLIENT_IP_HEADER` | `X-Real-IP` |
| `FEATUREGATE_SEED_DEMO`, `DEMO_PASSWORD`, `FEATUREGATE_PUBLIC_DEMO` | only for a demo |

Set the variables before the first deployment, because the demo workspace is loaded only while the database is being created. Deploy `web` first and `worker` when `web` is healthy, so the tables exist. Later deployments can go out together as long as migrations only add to the schema.

Railway replaces `X-Real-IP`, so visitors can't choose the address they are counted under. We sent requests without a key, each claiming a different address, and the limit still applied after 60.

### Cloudflare in front

Cloudflare answers visitors and passes each request on. The application, the worker and the database stay on Railway, because they have to keep running and Cloudflare Workers don't run a Rails server.

1. Add the domain to `web` in Railway. It names a `CNAME` and a `TXT` record.
2. Create both records in Cloudflare with the proxy off ("DNS only"), and wait until Railway has issued the certificate.
3. Set `FEATUREGATE_HOST` to the domain.
4. Turn the proxy on for the `CNAME` record. The SSL/TLS mode of the zone has to be Full.

Leave `FEATUREGATE_CLIENT_IP_HEADER` at `X-Real-IP`. On 25 December 2026 Railway put the visitor's own address there for requests that came through Cloudflare, and ignored made-up `X-Real-IP`, `X-Forwarded-For` and `CF-Connecting-IP` headers, also on requests that went around Cloudflare. Check this again if you change the setup.

Pages carry `Cache-Control: no-transform`, so Cloudflare doesn't mask the email addresses in member lists or add scripts of its own. Keep Bot Fight Mode off for the domain: it can challenge servers that ask for flags, and an SDK can't answer a challenge.

### Cost and backups

Railway bills memory and CPU by use. With almost no visitors, the three services used about 600 MB of memory and 2% of one CPU core on 25 December 2026. At that day's prices this comes to 6 to 7 US dollars a month. Give `web` and `worker` a memory limit, and set a usage limit for the workspace. Backups aren't part of this setup: turn them on for the PostgreSQL volume before you keep anything there that you can't lose.

## Secrets

FeatureGate doesn't use Rails' encrypted credentials file. Every secret comes from the environment, so there is no key file to lose or commit by accident. Create each one with `openssl rand -hex 64`, keep them in your secret manager, and limit who can read `.env`.

| Secret | If you change it |
| --- | --- |
| `SECRET_KEY_BASE` | Everyone is signed out, open password reset links stop working |
| `FEATUREGATE_API_KEY_PEPPER` | Every API key stops working. Issue new ones first if you must. |
| `POSTGRES_PASSWORD` | Change it in PostgreSQL as well. The variable only counts when the volume is created. |

The application refuses to start without the pepper.

## Upgrades and migrations

The web container runs `db:prepare` before it serves requests. The worker waits until the web container is healthy, so it never sees an old schema.

1. Take a backup.
2. Build the new image with its own tag: `FEATUREGATE_VERSION=<commit> docker compose -f compose.production.yaml build`
3. Start it with the same variable: `FEATUREGATE_VERSION=<commit> docker compose -f compose.production.yaml up -d`
4. Check `/health/ready`, sign in, and evaluate a flag.

With several web hosts, run `bin/rails db:migrate` once from the new image, then replace the hosts one after another. That only works when migrations keep the running version working: add columns and tables first, remove old ones in a later release.

There is a short interruption with a single web container. SDKs answer with their defaults during that time, or with last-known values if that is turned on.

## Rolling back the application

Start the previous image with its tag. This is safe while the newer release only added to the schema. If it removed or changed something, restore the backup taken before the upgrade, and accept that changes since then are lost.

This is about the application. Rolling back a flag is a button in the dashboard, described in [workflows.md](workflows.md).

## Backup and restore

Everything is in PostgreSQL. Back up the secrets separately, because a restored database needs the same pepper for its API keys to work.

```sh
docker compose -f compose.production.yaml exec -T db \
  pg_dump -U featuregate -Fc featuregate > featuregate-$(date +%F).dump
```

In PowerShell, `>` would damage the file. Write it inside the container and copy it out:

```powershell
docker compose -f compose.production.yaml exec db pg_dump -U featuregate -Fc -f /tmp/featuregate.dump featuregate
docker compose -f compose.production.yaml cp db:/tmp/featuregate.dump .
```

Restore into a new, empty database and compare before you switch:

```sh
docker compose -f compose.production.yaml exec db createdb -U featuregate restored
docker compose -f compose.production.yaml exec -T db \
  pg_restore -U featuregate -d restored --exit-on-error < featuregate-2026-12-23.dump
```

Then stop `web` and `worker`, point `DATABASE_URL` at the restored database, and start them. Practise this before you need it. `script/smoke_test` restores a dump and compares versions, audit events and triggers.

Dumps contain names, email addresses and password hashes. Encrypt them and limit access.

## Health and monitoring

| Check | Meaning |
| --- | --- |
| `GET /health/live` | The web process answers. Docker uses it. |
| `GET /health/ready` | The database can be reached too. Use it for your proxy. |

The worker has no port. These queries show whether it works:

```sql
-- Heartbeats: rows older than two minutes mean a stopped worker
SELECT kind, max(last_heartbeat_at) FROM solid_queue_processes GROUP BY kind;

-- Undelivered events: more than a minute old means a problem
SELECT count(*), min(created_at) FROM outbox_events WHERE processed_at IS NULL;

-- Jobs that failed for good
SELECT count(*) FROM solid_queue_failed_executions;

-- Rollout steps that are late
SELECT count(*) FROM rollout_steps s JOIN rollout_plans p ON p.id = s.rollout_plan_id
WHERE p.state = 'active' AND s.state = 'pending' AND s.scheduled_at < now() - interval '5 minutes';
```

A stopped worker delays scheduled steps and live updates, and the automatic brake checks only when someone runs a step by hand. Evaluations, edits, approvals and the kill switch keep working.

Logs go to standard output, one request id per line. The same id is in API errors and in the audit log.

## Caching

| Where | What | How long |
| --- | --- | --- |
| API | Nothing. Each evaluation reads the current version. | None |
| Dashboard | Statistics of an environment | Up to 60 seconds, dropped early when a flag changes |
| SDK, off unless configured | Last-known answers, used only when the API can't be reached | Up to the age you set |
| Browser | Styles, scripts and fonts with a digest in their name | A year |

## Capacity

[testing.md](testing.md) has measurements from a laptop. Evaluation is limited by CPU time in the web processes, so raise `WEB_CONCURRENCY` first. Each web process uses up to `RAILS_MAX_THREADS` database connections and the worker a few more, and PostgreSQL allows 100 by default.

Memory measured on 25 December 2026 with `docker stats`, for the production image with the demo workspace, one web process, one job process and 300 page views: web 164 MB, worker 239 MB, PostgreSQL 72 MB. More web processes, more data and longer uptime need more.

## Checking an image

```sh
bash script/smoke_test
```

This builds the production image, starts it next to an empty database with throwaway secrets on port 3900, checks headers, cookies, evaluation, limits, the worker, logs and a restore, and removes everything it created.
