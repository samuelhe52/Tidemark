# 013 — CC Switch managed Claude accounts: Action log

## Outcome (2027-01-02)

Claude shows one quota row per user UUID, whichever slot CC Switch has the login in. `LocalSources.claudeAccounts` uses the default profile for the active login and the registry's config directories for the others. A missing or mismatched managed profile still gets a row, but no CLI invocation. The profile and cache are checked again after `/usage`.

The first implementation keyed accounts by user and organization. Three of its first four review findings came from that key alone, so it was removed; the plan records the remaining limit.

A second Claude login first appeared at the end of the saved order, after Codex, which split Claude Code into two dashboard sections. New accounts now go after the last account of their service. Saved orders are not rewritten.

## Evidence

- With CC Switch 4.0.67 and Claude Code 2.1.358 on 2027-01-02, both managed profiles contained identity metadata, but neither contained a usage cache before the first refresh.
- The final data layer, run against both logins with a separate support directory, returned current five-hour and weekly readings for each and left the default login unchanged. The app was not relaunched after the organization key was removed.
- Both managed profiles had `statusLine` configured. A simulated shared tap replaced the default account's 17% used reading with another session's 90%. A timestamp alone cannot establish the writer. `sharedStatuslineCannotReplaceTheDefaultAccountsCache` covers the boundary.
- `managedClaudeFollowsTheLoginAcrossSlots` simulates switching with empty caches and a failed refresh of the new default. The other login still refreshes from its new location.

## Accepted limits

The final review reproduced wrong-organization quota for a user with two organizations (see the plan's limit) and one race: if CC Switch activates a login while an earlier account's refresh is running, its `/usage` still runs in the old directory. That run fails and the account backs off for about a minute. The maintainer accepted both as minor.
