# 012 — Inline quota forecasts: Plan

| | |
| --- | --- |
| **Status** | Implemented ([action](001-action.md)) |
| **Anchor date** | 2026-12-28 |
| **Related** | [Dashboard](../001-companion-foundation/design.md#3-dashboard), [Display preferences](../006-settings/000-plan.md) |

## Decision

Replace the earliest weekly warning above each account with a forecast in each affected tile. The old notice could appear for a tiny overshoot. Showing a positive badge when users spend less than their allowance would encourage using quota unnecessarily. Leave those tiles quiet.

Compare rounded percent used with rounded percent of the window elapsed at the reading. Warn on weekly windows at +3 points (Fast) and +20 (Rapid). Five-hour windows often see short bursts, so warn only at +20. Include model and group windows. Other durations, including 30 days, get reset times but no pace warnings.

Keep the one-hour minimum, freshness checks and unrounded average-rate calculation. Show an arrow beside the name, and estimated exhaustion below the reset in orange or red. No new hover interaction. Preserve the full date, source and age in the existing tooltip and accessibility description.

## Fit and validation

The 44-point ring leaves a 98-point text column in each half of the dashboard. Keep clock labels to local time today and month/day plus time otherwise. A weekday alone is ambiguous for a 30-day window. A year and date/time connective can wrap at New Year. Preserve the user's clock convention and countdown preference.

Test warning thresholds, aging readings, and scoped windows. Check native tile layout in countdown and clock modes, including 12-hour times, year rollover and 30-day resets. A narrow column must not drop a timestamp.
