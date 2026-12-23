# Workflows and business rules

## From sign-up to the first flag

1. Someone signs up and creates a workspace. They become its owner.
2. A first project is created with development, staging and production.
3. A flag gets a key, a type and its variations. It starts switched off in every environment.
4. An owner or admin creates an API key for an environment and copies it. It is shown once.
5. The application asks for the flag and gets the off variation until someone turns it on.

Colleagues join through an invitation link that is valid for seven days and works once, for the invited address only. It is sent by email if mail is configured, and shown once to the person who invited either way.

## How a value is chosen

```mermaid
flowchart TD
  request[Request with a flag key, a context and a default] --> known{Does the flag exist here?}
  known -- no --> notfound[Caller's default: FLAG_NOT_FOUND]
  known -- yes --> on{On and not archived?}
  on -- no --> off[Off variation: OFF]
  on -- yes --> rules{First rule whose conditions all match}
  rules -- one variation --> match[TARGET_MATCH or SEGMENT_MATCH]
  rules -- percentages --> key{Targeting key sent?}
  rules -- none matches --> default{Default}
  default -- one variation --> fixed[DEFAULT]
  default -- percentages --> key
  key -- yes --> rollout[Variation of the bucket: ROLLOUT]
  key -- no --> fixed
```

| Rule | Detail |
| --- | --- |
| Order | Rules are checked from top to bottom, and the first match decides |
| Conditions | All conditions of a rule must match. Up to 20 rules with 10 conditions each. |
| Operators | equals, does not equal, is one of, is not one of, greater, at least, less, at most, exists, is in segment |
| Types | Values are compared by type. The text `"5"` isn't the number `5`, and `5` equals `5.0`. |
| Missing attributes | Every comparison with a missing attribute fails, including "does not equal". `exists` tests for it. |
| Segments | A rule pins one version of a segment. A new segment version changes nothing until someone picks it in the flag's targeting. |

The complete list of reasons is `OFF`, `TARGET_MATCH`, `SEGMENT_MATCH`, `ROLLOUT`, `DEFAULT`, `FLAG_NOT_FOUND`, `INVALID_CONTEXT` and `ERROR`. The API never explains which rule matched. The dashboard's tester does, for people who are allowed to test.

## Changing a flag

| Environment | What happens on save |
| --- | --- |
| Development, staging | A new version is live immediately |
| Production | A change request is created and nothing changes yet |

If someone else saved in the meantime, the answer is HTTP 409. The editor keeps what was typed, so it can be compared and saved again.

### Change requests

```mermaid
stateDiagram-v2
  [*] --> draft: save for later
  [*] --> pending: submit
  draft --> pending: submit
  pending --> approved: second person approves
  pending --> rejected: rejected with a note
  approved --> rejected: rejected with a note
  approved --> applied: apply
  draft --> cancelled
  pending --> cancelled
  approved --> cancelled
  draft --> stale: the flag changed
  pending --> stale: the flag changed
  approved --> stale: the flag changed
  applied --> [*]
  rejected --> [*]
  cancelled --> [*]
  stale --> [*]
```

- The proposal is a frozen copy with a checksum. What was reviewed is exactly what gets applied, or nothing.
- The person who asked can't approve. The application and the database both refuse it.
- An owner's own changes need another owner or a release manager as well.
- Approving and applying are separate, so an approved change can wait for the right moment.
- Any other change to the flag in that environment puts open requests out of date.

### Copying between environments

A flag's page has a **Copy to** button for the next environment: from development to staging, and from staging to production. **Compare** opens the same page for any two environments. Everyone in the workspace can compare. Copying needs permission to change the target.

| Difference | Ticked at first | What a copy does |
| --- | --- | --- |
| A rule that is new or changed | Yes | Takes the rule as it is in the source |
| A rule that only the target has | No | Removes it from the target |
| Default variation or percentages | Yes, unless a rollout is open in the target | Takes the source's default |
| Variation when off, rule order | Yes | Takes the source's |
| On or off | No | Turns the flag on or off in the target |

- What isn't ticked stays as it is in the target. A rule that is left out keeps its place.
- Rules that were typed in twice are matched by their name, so they show up as one changed rule.
- The target keeps its own salt. The people inside 10% in production are not the ones inside 10% in staging, and a copy doesn't change who they are.
- In production, a copy is a change request. In other environments it is live immediately.
- The request keeps the source version. If the source changes afterwards, the request page says so, and the request still holds what was copied.
- If either environment changes while the page is open, the answer is HTTP 409 with the differences as they are now.

## Staged rollouts

A plan raises one variation in up to ten steps, for example 10%, 50% and 100%. Each step is larger than the one before it and can have a time. The flag has to be on.

```mermaid
stateDiagram-v2
  [*] --> pending_approval: production
  [*] --> active: other environments
  pending_approval --> active: second person approves the whole plan
  pending_approval --> rejected
  active --> active: step runs
  active --> completed: last step ran
  active --> paused: the brake holds it
  paused --> active: a person continues it
  active --> reverted: the brake puts everyone back
  pending_approval --> cancelled
  active --> cancelled: cancelled, or kill switch
  paused --> cancelled: cancelled, or kill switch
  pending_approval --> stale: the flag changed
  active --> stale: the flag changed
  paused --> stale: the flag changed
  completed --> [*]
  reverted --> [*]
  rejected --> [*]
  cancelled --> [*]
  stale --> [*]
```

- Steps with a time run by themselves, up to about 30 seconds late. Steps without one wait for a person. The next step can always be run early.
- Each step is a new version of the configuration, so it can be rolled back like any other.
- Cancelling stops future steps and keeps the percentage that is live.
- A step runs once, even if its job is delivered several times.
- The first step has to change something. After a rollout was cancelled at 10%, a new plan starts above 10%.
- Without a brake, nothing here looks at error rates.

### Automatic brake

A plan can have a brake. The reviewer approves it together with the steps.

| Setting | Default | Meaning |
| --- | --- | --- |
| Allowed difference | 2 percentage points | How much more often the new variation may fail |
| Results needed | 100 | Results each variation needs before they are compared |
| When it stops | Hold the percentage | Or put everyone back to the default from before the rollout, and close the plan |

```mermaid
flowchart TD
  app[Your application records ok or failed] --> sdk[SDK sends totals every 10 seconds]
  sdk --> counts[Counts per flag, variation and minute]
  counts --> check{Every 30 seconds, and before each step: clearly worse?}
  check -- too few results --> wait[Scheduled steps wait]
  check -- no --> go[Steps run as planned]
  check -- yes --> act{What does the plan say?}
  act -- hold --> paused[Percentage stays, no further step, email]
  act -- put back --> reverted[New version with the earlier default, email]
  paused --> person{A person decides}
  person -- continue, with a reason --> counts
  person -- cancel or kill switch --> done[Plan closed]
```

**What is compared.** The variation being rolled out against the one it replaces. Counting starts at the first full minute after a step, and again after someone continues the rollout. All results since then are compared, and the last 30 minutes on their own as well, so a failure that starts late in a long step isn't hidden by the good results before it.

**When it stops.** All three have to be true:

1. Both variations have the results the plan asks for.
2. The new variation's failure rate is higher by more than the allowed difference.
3. The rates are at least 5 standard errors apart, in a two-proportion test with a continuity correction. Checks repeat all day, and this keeps chance from stopping a healthy rollout. [testing.md](testing.md#how-well-the-brake-works) has the numbers behind it.

**What it doesn't do**

- It doesn't look at your application. It compares what the application says about itself, and nothing else.
- Scheduled steps wait while there are too few results, and later steps move back by the same time. A person can still run a step early. That is refused only if the brake finds a problem at that moment.
- The first step has no results yet, so it runs without a check. Start small.
- It stops watching when the last step has run. Let a rollout stay at a large percentage for a while before it reaches 100%.
- At 100%, or with a rule that serves everyone, nobody gets the old variation and there is nothing to compare.
- People matched by a rule count too if they get one of the two variations. The brake doesn't change rules.
- "Put everyone back" restores the default from before the rollout without a second person, because the reviewer approved that with the plan.

Continuing and cancelling need the permission to run production steps. Continuing also needs a reason, which goes to the audit log.

## Kill switch

1. An owner or release manager presses **Kill switch** on the flag and gives a reason. In staging and development, people who may edit there can use it too.
2. In one transaction the flag is turned off, open requests go out of date, the running rollout is cancelled, and the audit and outbox events are written.
3. The next evaluation returns the off variation.
4. The flag page shows whether the change has reached the API and open dashboards.

It is the only production change without a second person. It never fails because someone edited the flag a moment earlier.

**How fast it is.** The API reads the current version for each request, so there is no server cache to wait for. An SDK whose optional last-known cache is on can keep an older value while it can't reach the API, up to the maximum age you set. Without that cache it returns the default in your code. For that reason, choose defaults that are safe.

Turning the flag on again is an ordinary change and needs review in production.

## Rollback

A rollback copies an earlier configuration into a new version. If version 5 is wrong, rolling back to version 3 creates version 6. History keeps all of them. In production, a rollback is a change request: use the kill switch when it can't wait.

## Archiving

| What | Condition | Effect |
| --- | --- | --- |
| Flag | Off in production, key typed to confirm | Serves its off variation with the reason `OFF`. Its open work is closed. |
| Project | No flag on in production | Callers get their own defaults |
| Variation | Not served in any environment | Can't be chosen any more, and history keeps it. One that no version ever mentioned is deleted. |
| Segment | Not used by any flag | Can't be chosen any more |

Requiring "off in production" first keeps archiving from becoming a way around review. Flags, projects and segments are never deleted.

## API keys

- A key belongs to one environment and has the scopes `evaluate`, `events` or both.
- Rotating creates a new key. The old one stops immediately or after a grace period, so services can be updated one after another.
- Revoking takes effect on the next request.
- `last_used_at` is updated at most once a minute.

## Telemetry

The API counts its own evaluations. `POST /api/v1/events` is for evaluations it couldn't see, such as those answered from an SDK's last-known cache. Each event has an id. Repeating it within 24 hours isn't counted again, so sending a batch twice is safe. Unknown flags, unknown variations and events older than a day are rejected one by one without failing the batch.

Counters hold the flag, variation, reason, count, errors and time per hour. They never hold a targeting key or an attribute.

## Results

`POST /api/v1/outcomes` takes totals of what worked and what failed per variation. The SDKs send them when the application calls `record`. Each report has an id, and the API counts a repeated report once within 24 hours. Results belong to the minute in which they arrive, so an SDK gives up on a report after a minute instead of delivering old failures to a later step.
