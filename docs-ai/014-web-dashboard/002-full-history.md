# 014.002 — Full usage history

## Context

On 2027-01-02, after trying the first version, the maintainer asked for the web usage panel to work like the companion's: the same six ranges, the same breakdowns over time, by app and by model, and details on hover. They also asked to upload statistics for all time. Version 1 deliberately excluded model usage, cost and request counts, so this reverses that part of the [data boundary](000-plan.md#data-boundary).

## Decision

**Snapshot version 2 sends the companion's own answers.** The Mac reads all six `UsageHistoryRange` cases and sends each one's buckets, apps and models, plus the daily totals for the all-time heat map. Sending daily rows and adding them up in the page would be smaller, but the last 24 hours, rollup days and deduplication follow CC Switch's rules; a second implementation would drift from the numbers in the companion.

- **`history`** (optional): `latestRecordAt` (optional) and `ranges`, with all of `today`, `24h`, `7d`, `14d`, `30d`, `all`. If any range fails to read, omit `history`. It is never partial and never zero.
- **One range:** `buckets`, `apps`, `models`; `all` also has `days`.
- **One row:** `[label, requests, cost, input, output, cacheWrite, cacheRead]`. Keys would more than double the size of a long history.
- **Labels:** a bucket's start on the Mac's clock, `yyyy-MM-dd` or `yyyy-MM-ddTHH:mm`. An hour repeats when daylight saving time ends. Apps use CC Switch's app type; models use its display name, else the model ID.
- **Window:** adds optional `durationSeconds`, and `forecast` (`pace`: `fast` or `rapid`, `runsOutAt`) from `QuotaWindow.paceWarning`. The page shows the Mac's verdict, so [012](../012-quota-pace/000-plan.md)'s thresholds exist once.

App types and model names are now the only free-form text that leaves the Mac. A custom gateway can put anything in a model ID, so the Settings pane and README say these names are sent. The page inserts them as text, never as markup. Accounts, email addresses and individual requests still stay on the Mac. `latestRecordAt` is the one request time sent.

**An upgraded server starts empty** if its stored record has an older version. Failing closed there, as it does for a corrupt record, would stop the service on every contract change. Upgrade the server before the Mac.

## Evidence

On the maintainer's database (10 months, 58 models) the whole body is 32 KB, or 12 KB compressed, and takes 0.4 s to read and encode in a debug build. The server limit rises from 64 KB to 1 MB because a history can reach back 20 years. `UsageHistoryTests.viewsAddRollupsDedupSessionsAndNormalizeInput` checks the rows against the companion's history; `Server/test.mjs` covers validation and the stored-version upgrade.
