# 012 — Inline quota forecasts: Action Log

## Outcome (2026-12-28)

Each qualifying window shows its own estimated exhaustion time, including simultaneous warnings for different models. The account-wide notice is gone. `QuotaWindow.paceWarning(at:)` uses the duration so model and group limits follow the same thresholds as the overall limit. Only the warning level uses the difference between rounded percentages. A delayed reading still projects from the observation, not from the time the user opens the dashboard.

The arrow sits beside the name so both timestamps have the full text column. A line too wide for that column uses the condensed system face. If a pair still cannot fit, the dashboard stacks those tiles. Gemini keeps its scrolling strip, but targets the same column width first: sizing to the maximum scrollable width cut off the second forecast in the initial 12-hour rendering.

Clock labels format month/day and local hour/minute separately, preserving date order and hour cycle without a year or connective. The existing tooltip and accessibility description include the full dates. No new settings or stored data.

## Evidence

- `QuotaProjectionTests` covers rounding on either side of a warning boundary, the one-hour gate, aging readings, and suppression of 30-day warnings.
- An offscreen AppKit dashboard with synthetic accounts rendered 12-hour (`en_US`) and 24-hour (`en_GB`, `en_CN`) clocks and countdowns. With a Dec 28 observation, the Jan 3 weekly and Jan 24 monthly resets fit alongside the other tiles. All sampled rows stayed 44 points high, with both leading Gemini tiles inside the viewport. The probe checked label widths, warning counts, symbols, and the year in tooltips. It did not exercise live account fetching.
