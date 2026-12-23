# 011 — Codex token ownership: Plan

| | |
| --- | --- |
| **Status** | Implemented ([action](001-action.md)) |
| **Anchor date** | 2026-12-23 |
| **Related** | Replaces the credential decision in [003](../003-direct-multi-account-quota/000-plan.md) |

## Background

003 let Tidemark renew CC Switch's managed Codex accounts and write the new tokens
back to `codex_oauth_auth.json`. On 2026-12-23 that signed both apps out of two accounts.

A Codex refresh token works once. CC Switch 4.0.60 reads its store only at launch and
writes every account back from memory on each save (`load_from_disk_sync`,
`save_to_disk`), so it never sees Tidemark's renewal and later overwrites it with the
spent token. Tidemark then retries the spent token and is rejected. CC Switch keeps
working on its in-memory access token, which hides the damage until it restarts.

003 recorded this race as an accepted limitation. It is not rare: any CC Switch save
after a Tidemark renewal triggers it.

## Goals

- Never spend a refresh token that Codex or CC Switch holds, and never write their files.
- Keep quotas current for accounts Codex is not using, without making the maintainer
  switch between accounts to do it.

## Design

The quota request needs only an access token and the workspace ID. Codex 0.180.0 keeps
the active account's access token in `auth.json`. CC Switch 4.0.60 saves none, so for an
inactive account a refresh token is all its store offers.

Tidemark tries these in order, moving on when one is rejected with 401:

1. Tidemark's own sign-in, made with OpenAI's device-code flow and renewed only by Tidemark.
2. Codex's current sign-in, for the active account. Read-only.
3. An access token in CC Switch's store. No release saves one yet;
   [PR 10410](https://github.com/farion1231/cc-switch/pull/10410) proposes it.
4. A copy of the access token Codex used while the account was active. Never renewed.

Own sign-ins and copies live in one Keychain item (`CodexTokenStore`). A file lock
serializes Tidemark processes.

## Alternatives & decisions

| Choice | Reason |
| --- | --- |
| Key tokens by user and workspace, not email. | One email can belong to several workspaces, each with its own quota. |
| Offer both sign-ins and copies. | A sign-in needs no upkeep. A copy needs no sign-in, but lasts only about 10 days after its token was issued. The maintainer did not want switching accounts to be the only way to stay current. |
| Do not renew while CC Switch is closed. | It would avoid extra sign-ins, but four of seven restarts in eight days took one to three seconds, too short to renew safely, and it keeps Tidemark writing the shared store. |
| Do not restore a rolled-back token. | CC Switch would still hold the spent token in memory and fail once its access token expired. |
| Never overwrite an unreadable Keychain item. | Saving over sign-ins Tidemark could not read would lose them. |
| End a sign-in failure's wait when the account's tokens change. | Backoff kept showing "Sign-in expired" for up to 30 minutes after a new sign-in. Rate limits keep their wait. |

## Validation and acceptance criteria

- CC Switch's store and `auth.json` are byte-identical after live refreshes.
- An account's quota stays live after switching away from it.
- One Tidemark sign-in does not disturb the same account in CC Switch.
