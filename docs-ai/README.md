# Tidemark design and decision records

This directory records why Tidemark is built this way and what actually shipped.
Use the [workflow](workflow.md) for substantial new features and decision-shaping
fixes. Ordinary tasks do not need numbered documentation.

## Index

| ID | Anchor date | Topic / plan | Status | Outcome |
| --- | --- | --- | --- | --- |
| 001 | 2026-11-02 | [Companion foundation: product design and scaffold](001-companion-foundation/000-plan.md) | In progress — first native companion and passive quota slice delivered | [Scaffold](001-companion-foundation/002-scaffold.md), [single-source design and build settings](001-companion-foundation/003-single-source-design.md), [first companion](001-companion-foundation/004-first-companion.md) |
| 002 | 2026-11-03 | [Live quota and a native companion surface](002-live-quota-native-surface/000-plan.md) | Implemented | [Action record](002-live-quota-native-surface/001-action.md) |
| 003 | 2026-11-03 | [Direct multi-account quota](003-direct-multi-account-quota/000-plan.md) | Implemented — credential reuse superseded by 011 | [Action record](003-direct-multi-account-quota/001-action.md), [account visibility](003-direct-multi-account-quota/002-account-visibility.md) |
| 004 | 2026-11-03 | [Usage history in the dashboard](004-usage-history/000-plan.md) | Implemented — runtime layout check pending | [Action record](004-usage-history/001-action.md), [chart and model views](004-usage-history/002-views-and-14-day.md), [all-time heat map](004-usage-history/003-all-time-heatmap.md), [shared history cache](004-usage-history/004-shared-history-cache.md) |
| 005 | 2026-11-03 | [Glass dock tab that morphs into the orb](005-glass-dock-morph/000-plan.md) | Implemented — runtime morph check pending | [Action record](005-glass-dock-morph/001-action.md) |
| 006 | 2026-11-03 | [Companion settings](006-settings/000-plan.md) | Implemented — runtime verification pending | [Action record](006-settings/001-action.md) |
| 007 | 2026-11-03 | [Request logs in the dashboard](007-request-logs/000-plan.md) | Implemented — runtime check partly pending | [Action record](007-request-logs/001-action.md), [review fixes](007-request-logs/002-review-fixes.md), [UI and model names](007-request-logs/003-ui-and-model-names.md), [gesture routing](007-request-logs/004-gesture-routing.md) |
| 008 | 2026-11-07 | [Live Claude usage through Claude Code](008-claude-usage-via-cli/000-plan.md) | Implemented — post-renewal prompt check pending | [Action record](008-claude-usage-via-cli/001-action.md), [cache freshness](008-claude-usage-via-cli/002-cache-freshness.md), [run hardening](008-claude-usage-via-cli/003-run-hardening.md), [proxy routing](008-claude-usage-via-cli/004-proxy-routing.md), [proxy setting](008-claude-usage-via-cli/005-proxy-setting.md) |
| 009 | 2026-11-09 | [Release notarization without an Xcode account](009-release-notarization/000-plan.md) | Implemented — not yet exercised by a published release | [Action record](009-release-notarization/001-action.md) |
| 010 | 2026-11-26 | [Gemini plan quota through the Antigravity CLI](010-gemini-plan-quota/000-plan.md) | Implemented — trackpad layout check pending | [Action record](010-gemini-plan-quota/001-action.md), [coordinated refresh and lookup](010-gemini-plan-quota/002-coordinated-refresh-and-lookup.md) |
| 011 | 2026-12-23 | [Codex token ownership](011-codex-token-ownership/000-plan.md) | Implemented | [Action record](011-codex-token-ownership/001-action.md) |
| 012 | 2026-12-28 | [Inline quota forecasts](012-quota-pace/000-plan.md) | Implemented | [Action record](012-quota-pace/001-action.md) |
| 013 | 2027-01-02 | [CC Switch managed Claude accounts](013-managed-claude-accounts/000-plan.md) | Implemented | [Action record](013-managed-claude-accounts/001-action.md) |
| 014 | 2027-01-02 | [Self-hosted usage dashboard](014-web-dashboard/000-plan.md) | Implemented | [Action record](014-web-dashboard/001-action.md), [full history](014-web-dashboard/002-full-history.md), [incremental uploads](014-web-dashboard/003-incremental-uploads.md) |

## Find a contract or source

- [Product requirements](001-companion-foundation/PRD.md).
- [Design contract](001-companion-foundation/design.md): behavior, data sources, skins.
- [Orb art-direction concepts](001-companion-foundation/orb-concepts.html) (not approved).
- [Codex design review, rounds 1–3](001-companion-foundation/historical/codex-review.md).
