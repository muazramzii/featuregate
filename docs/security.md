# Security

## What is protected

| Asset | Threat | Protection |
| --- | --- | --- |
| One workspace's flags, keys and audit log | A member of another workspace guessing ids or URLs | Lookups start from the membership or the API key. Policies compare the workspace again. Answers are 404. |
| Production configuration | One person, or one stolen account, changing it alone | Second-person approval, refused self-approval in application and database |
| Reviewed changes | Applying something other than what was reviewed | Frozen proposal, checksum, version check under a lock |
| Running rollouts | A stolen key reporting made-up results | Only keys with the `events` scope can report. The brake can stop a rollout or put back the earlier default, and nothing else. See accepted risks. |
| API keys | Theft from the database or logs | Only a keyed digest is stored, logs are filtered, keys can expire, rotate and be revoked |
| Customer data in contexts | Leaking through logs, metrics or the audit log | Never stored, filtered from logs, rule values left out of audit events |
| Accounts | Guessing passwords | bcrypt, length rules, throttling, temporary lock, neutral messages |
| Dashboard users | Script injection, forged requests, framing | Escaped templates, strict content security policy, CSRF tokens, `X-Frame-Options: DENY` |

## Permissions

The table lives in `app/models/permissions.rb`. A test checks every role against every action.

| Capability | Owner | Admin | Developer | QA | Release manager | Viewer |
| --- | --- | --- | --- | --- | --- | --- |
| View everything except secrets | Yes | Yes | Yes | Yes | Yes | Yes |
| Test flags with a sample context | Yes | Yes | Yes | Yes | Yes | No |
| Workspace settings, retention, audit purge | Yes | No | No | No | No | No |
| Members and invitations | Yes | Yes, except owners | No | No | No | No |
| Projects and environments | Yes | Yes | No | No | No | No |
| API keys | Yes | Yes | No | No | No | No |
| Flags, variations and segments | Yes | Yes | Yes | No | No | No |
| Edit development | Yes | Yes | Yes | No | No | No |
| Edit staging | Yes | Yes | Yes | Yes | No | No |
| Propose production changes | Yes | Yes | Yes | No | Yes | No |
| Approve, reject and apply in production | Yes, not their own | No | No | No | Yes, not their own | No |
| Production kill switch | Yes | No | No | No | Yes | No |

A workspace always keeps at least one owner. Only owners can invite, change or remove owners.

"Not their own" is about approval. After someone else approved a request, its author can apply it if their role allows applying.

## API keys

A key looks like `fgk_<12 characters>_<43 characters>`. The first part finds the row. The second part is 256 random bits. The database stores HMAC-SHA256 of it with a pepper from the environment, so a stolen database alone doesn't contain usable keys or anything to test guesses with. Comparison takes constant time, also for unknown prefixes.

A key can read evaluations and send telemetry and results for one environment. It can't change a flag and can't sign in. Results can make the automatic brake stop a rollout, so give the `events` scope only to services that report them. It can evaluate every flag there, so keep it on servers.

## Sessions and browsers

- Session cookies are encrypted, `HttpOnly`, `SameSite=Lax`, and `Secure` in production. Sessions end after 12 hours without activity.
- Passwords have 12 to 72 characters. Ten wrong ones lock the account for 15 minutes.
- Sign-in and password reset give the same answer whether or not an address has an account.
- The content security policy allows only this origin, with a nonce for the few inline scripts. No third-party script, font or image is loaded.
- Every form and dashboard request carries a CSRF token. The API uses no cookies, so there is nothing to forge.
- Production redirects to HTTPS, sends HSTS and refuses unknown host names.

## Limits

| What | Limit |
| --- | --- |
| Evaluations, events and results per key | 6,000 requests a minute (`FEATUREGATE_API_RATE_LIMIT`) |
| API requests without a well-formed key, per address | 60 a minute |
| Sign-in | 20 a minute per address, 10 in 5 minutes per account (not counted per account for the accounts of a [public demo](deployment.md#public-demo)) |
| Sign-up, per address | 20 an hour |
| Password reset, per address | 10 in 15 minutes |
| Invitation links, per address | 30 in 5 minutes |
| API body | 256 KB |
| Batch | 100 flags, 500 events, 500 results |
| Context | 50 attributes, 1 KB per text |

Behind a proxy, make sure it sets `X-Forwarded-For` itself, or every visitor counts as one address. The `Forwarded` header is ignored, because most proxies pass it on as the visitor sent it. Platforms that use a header of their own need `FEATUREGATE_CLIENT_IP_HEADER`, described in [deployment.md](deployment.md#settings).

## Audit log

Every change writes an event in the same transaction: who, what, where, why, before and after, and the request id. Secrets are redacted by name, and values used in targeting rules are left out, because they can identify people.

Triggers refuse updates and deletes. That protects against application bugs and misuse of the dashboard. It doesn't protect against someone who administers the database, because they can remove triggers. If you need that, copy the events to a system with separate administrators.

## Outgoing requests

The application makes no requests to addresses that users enter. The only outgoing traffic is email, if you configure it. Emails about a stopped rollout go to the people who planned and approved it, while they are members of the workspace.

## Checks

| Check | Where |
| --- | --- |
| Brakeman, bundler-audit, import map audit, npm audit | CI, and by hand with the commands in [testing.md](testing.md) |
| Tenant isolation, role permissions, CSRF, script injection, secrets in logs and pages | `spec/requests`, `spec/policies` |
| Non-root user, no compiler, headers, cookies, host names, body size | `script/smoke_test` against the production image |

These find known vulnerabilities and the mistakes the tests look for. They don't prove the absence of others, and there has been no external review or penetration test.

## Accepted risks

- No two-factor sign-in and no single sign-on yet.
- The pepper can't be rotated without issuing new keys.
- Whoever has a key with the `events` scope can report false results. That can stop a rollout, or hide that it is failing. It can't raise a percentage beyond the approved plan or turn a flag on.
- An owner can purge old audit events. The purge itself is recorded.
- Throttling counters and evaluation counts don't wait for the disk, so a database crash can reset the last moments.
- Everyone in a workspace can view all its projects. Use separate workspaces for separate audiences.

## Reporting a problem

Don't open a public issue for a vulnerability. Use GitHub's private vulnerability reporting on this repository if it is enabled, or contact the owner directly.
