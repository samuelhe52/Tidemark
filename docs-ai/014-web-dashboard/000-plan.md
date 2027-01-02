# 014 — Self-hosted usage dashboard: Plan

| | |
| --- | --- |
| **Status** | Implemented ([action](001-action.md)) |
| **Anchor date** | 2027-01-02 |
| **Related** | [Visibility](../003-direct-multi-account-quota/002-account-visibility.md), [history](../004-usage-history/000-plan.md), [settings](../006-settings/000-plan.md), [request logs](../007-request-logs/000-plan.md), [proxy](../008-claude-usage-via-cli/005-proxy-setting.md), [credential ownership](../011-codex-token-ownership/000-plan.md) |

## Background

The maintainer wants to read plan quotas and daily token counts away from the Mac. The site belongs to Tidemark, but a hostname, DNS provider and reverse proxy belong to an installation. No server needs access to an agent sign-in or the local database.

## Decisions

The maintainer answered the interactive plan on 2027-01-02:

- **2:** *(Superseded by [002](002-full-history.md): all ranges, all time.)* Send 30 calendar days including today, not 14. Use the Mac's calendar boundaries and the existing deduplicated history. The site can show 7, 14 or 30 days. A missing database is not 30 days of zero usage.
- **3.1:** publish every visible account in dashboard order, including new visible accounts. Do not maintain a second selection. Hiding an account removes its plan from the next snapshot; the daily totals still cover all apps and accounts.
- **3.2:** upload every five minutes, not every minute. Start after the first quota read and resume on wake or unlock. Keep uploads off by default, separate from Live Usage. Reuse quota observations; never start a provider request for the web dashboard. Cancel on stop, suspension or a change of destination. Do not replay a backlog.
- **5.1:** require a site password for all reads, including the event stream. Keep the write credential separate and scoped to one HTTPS origin in Keychain. Never follow an upload redirect. Do not put a credential in a URL, the page or UserDefaults.

## Data boundary

One Mac maintains one snapshot at `/v1/snapshot`. Full `PUT` on every upload is superseded by [003](003-incremental-uploads.md). Only an explicit set of fields crosses this boundary. *([002](002-full-history.md) replaces version 1 with version 2 and permits model usage, cost and request counts.)* In version 1, the upload contains neither identifiers, contact details, arbitrary provider text, provider secrets, logs, per-request timestamps, prompts, model usage, prices nor request counts. A quota scope such as the weekly Sonnet limit is part of the quota, not a breakdown of requests.

Version 1 uses JSON. The optional fields below are absent when unknown. All timestamps are UTC ISO 8601, and a date without a time is a Gregorian date on the Mac.

- `version: 1`, `capturedAt`, `intervalSeconds: 300`, `plans`, optional `days`.
- One plan: `service` (`claude`, `codex`, `gemini`), `number` (one-based position within that service), optional `tier` (known names only), `windows`.
- One window: `kind` (a known quota window or a duration, never an arbitrary provider label), `observedAt`, optional `usedPercent` and `resetsAt`. Keep the native rule: after reset, after 30 minutes, or for future observations, the fraction is unknown.
- One day: `date`, `input`, `output`, `cacheWrite`, `cacheRead`. These four disjoint counts add up to the total. No per-app or per-account keys.

The Node.js module in `Server/` accepts a bounded payload, rejects unknown fields, replaces a private file atomically, and sends the record `{receivedAt, snapshot}` to each authenticated `GET /v1/events` connection. A new connection gets the latest record or `null` first. Duplicate data must not inflate totals or move the upload time. A missed connection needs only the latest record. After three missed uploads the page marks the data late. Stopping uploads does not delete the last record.

## Validation

Exercise the privacy filter, history across dates, missing history, transport failures, origin changes and upload cadence. Verify the Mac build, the server's authentication and persistence across restart, updates to an open browser, both quota modes, the three ranges and day selection on desktop and phone. Verify the personal deployment over HTTPS, including denial without credentials. Keep installation secrets outside this repository.

## Amendments

- Updated 2027-01-02: Upload every range with apps, models, cost and requests — see [002-full-history.md](002-full-history.md)
- Updated 2027-01-02: Compress uploads and send history changes against the last acknowledged snapshot — see [003-incremental-uploads.md](003-incremental-uploads.md)
