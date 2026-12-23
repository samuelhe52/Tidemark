# 011 — Codex token ownership: Action Log

## Timeline

| Date | Change | Ref |
| --- | --- | --- |
| 2026-12-23 | Own sign-ins and copied access tokens replaced shared renewal | This commit |

## Outcome & current state (as of 2026-12-23)

- `ManagedCodexCredentials` is removed. Tidemark no longer writes `codex_oauth_auth.json`
  or sends its refresh tokens.
- `CodexTokenStore` holds own sign-ins and copies; `CodexOAuthClient` does the device-code
  sign-in and renewal; `UsageService.request` chooses the token.
- Settings > Accounts has Codex Sign-ins. Signing out deletes only Tidemark's tokens; it
  does not revoke them at OpenAI.
- `auth.json` is checked every five seconds, so an account active only briefly is still
  copied. An account active for less than that can be missed.
- Only accounts that have a row while inactive are copied: those in CC Switch or signed in
  to Tidemark. An account used only through `codex login` is not remembered after a switch.
- An account in both CC Switch and Tidemark keeps CC Switch's key, so its saved reading,
  position and visibility carry over.
- With Live Usage off, Tidemark may still read its own Keychain item to list accounts. It
  reads no other item.

## Evidence

- An access token still fetched quota 30 seconds after CC Switch renewed its account
  (Codex account in use, 2026-12-23), so a copy outlives a renewal. Not checked over days.
- `CodexTokenTests` covers byte-identical CC Switch storage, users sharing a workspace,
  fallback after 401, a failed save that must not replay a spent token, and the retry wait.
- In the running app with Live Usage on, the active account refreshed, its token was copied,
  and the SHA-256 of both `codex_oauth_auth.json` and `auth.json` stayed the same.
- The maintainer completed a device-code sign-in in the running app.

## Open issues

- Older Tidemark builds still renew CC Switch's accounts. Running one with Live Usage on
  brings the sign-outs back.
- After the maintainer signed in to Tidemark, all three accounts had live readings and
  CC Switch's store was unchanged. CC Switch has not renewed an account since, so whether
  its next renewal still succeeds is unconfirmed. Oh My Pi and CC Switch already hold
  separate sign-ins for one account.
