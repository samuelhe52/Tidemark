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

## The page

| Choice | Reason |
| --- | --- |
| One row per account with quota windows in shared columns, instead of a card of orbs per account. | Orbs took most of the first screen and could not be compared with each other. The usage panel now starts on the first screen. |
| A thin mark on each gauge shows where even use would be by now. | "62% used" says little without the time left. The mark is arithmetic on `durationSeconds`; only the Mac decides whether to warn. |
| The browser draws the all-time heat map or monthly bars with a control in the panel. | The companion has this in Settings, which the page does not have. |
| Details appear above the plot, not beside the pointer. | Beside it, they hid the neighboring bars. They move beside the mark only on a screen too short for either side of the plot. |
| Arrow keys move through the marks, and a tap keeps the details open. | Hover alone would leave phones and keyboards without the numbers. |
| Product logos come from `@lobehub/icons-static-svg` and interface icons from Lucide. | SF Symbols are licensed for apps on Apple platforms, not for websites. |

Bucket labels are parsed and formatted as UTC so that a viewer in another time zone sees the Mac's hours. The page says so only when the current hour has another name there; it cannot detect a half-hour difference within the same hour.

## Evidence

On the maintainer's database (10 months, 58 models) the whole body is 32 KB, or 12 KB compressed, and takes 0.4 s to read and encode in a debug build. The server limit rises from 64 KB to 1 MB because a history can reach back 20 years. `UsageHistoryTests.viewsAddRollupsDedupSessionsAndNormalizeInput` checks the rows against the companion's history; `Server/test.mjs` covers validation and the stored-version upgrade.

Checked with that history in Chromium and WebKit, in light and dark: hover, arrow keys, tap and tap away, every range and breakdown, no horizontal overflow from 320 to 1000 px, an upload arriving while a bar is selected, and a snapshot without plans or history.

## Open issues

An existing deployment needs the new server files, and its proxy must accept bodies over 64 KB.
