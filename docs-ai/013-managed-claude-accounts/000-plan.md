# 013 — CC Switch managed Claude accounts: Plan

| | |
| --- | --- |
| **Status** | Implemented ([action](001-action.md)) |
| **Anchor date** | 2027-01-02 |
| **Related** | Extends [008](../008-claude-usage-via-cli/000-plan.md); [account visibility](../003-direct-multi-account-quota/002-account-visibility.md) |

## Background

The maintainer now has two managed Claude sign-ins. Tidemark sees only the one in the default Claude Code profile. Both managed directories still contain matching profile metadata, but that does not tell us where to run `/usage`.

## Design

Checked 2027-01-02 with CC Switch 4.0.67 and Claude Code 2.1.358. CC Switch [moves the selected login](https://github.com/farion1231/cc-switch/blob/v4.0.67/src-tauri/src/services/claude_account/mod.rs) into the default slot. Match `~/.claude.json`'s `oauthAccount` to `claude_accounts.json` by account UUID. Use the default environment for that login, including an unmanaged one. For other entries, use `CLAUDE_CONFIG_DIR=~/.cc-switch/claude-accounts/<localId>/config` with an absolute path. The [literal path identifies the Keychain item](https://github.com/farion1231/cc-switch/blob/v4.0.67/src-tauri/src/services/claude_account/layout.rs). Tidemark reads neither credentials nor the Keychain item.

- Keep one row, gate and snapshot per user UUID, independent of the directory. The existing `claude:<accountUuid>` key stays, so saved readings and preferences carry over.
- Limit: one user with two organizations, such as a personal and a Team plan under one email, gets one row. The default login wins; otherwise the first registry key does. That row can also show the other organization's quota: profiles, saved readings and the statusline tap are checked by user only. An organization key was built and removed before release: it needed preference migration and account labels, and the maintainer's two logins are different users. Adding it later means migrating saved IDs.
- Read each profile's own cache. Never attribute a different profile's quota to the registry entry. CC Switch [mirrors settings](https://github.com/farion1231/cc-switch/blob/v4.0.67/src-tauri/src/services/claude_account/shared.rs) including the statusline script, so ignore the unnamed tap unless the default login is the only account.
- Keep 008's proxy, freshness and CLI isolation rules. Serialize Claude runs; a failure on one must not suppress the next. With Live Usage off, read local files only.

## Validation

Exercise switching, isolated live and passive readings, and duplicate users. Build the app and check the two local sign-ins without switching accounts.
