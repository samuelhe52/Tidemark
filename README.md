<div align="center">
  <h1>Tidemark</h1>

  <p>Claude Code and Codex quota, docked at the edge of your screen.</p>

  <p>
    <img src="https://img.shields.io/badge/platform-macOS_15+-34C759" alt="macOS 15+" />
    <img src="https://img.shields.io/badge/license-MIT-blue" alt="MIT License" />
  </p>

  <p><a href="README.zh-CN.md">简体中文</a></p>

  <img src="docs/images/dashboard.png" width="428" alt="The Tidemark dashboard showing Claude Code and Codex quota and usage" />
</div>

## Overview

Tidemark rests as a small glass tab on the edge of your screen. Hover to reveal an orb with a quota summary, click it to open the dashboard. It works on its own and is best alongside [CC Switch](https://github.com/farion1231/cc-switch).

<p align="center">
  <img src="docs/images/companion.gif" width="368" alt="The docked tab morphing into the orb with a quota summary" />
</p>

- Quota left and reset time for Claude Code and Codex, including all accounts managed by CC Switch.
- When usage runs ahead of schedule, the dashboard estimates when quota will run out. Five-hour limits warn only for rapid usage.
- Token usage and estimated cost from CC Switch's history.
- Missing or stale data shows as unknown with its age, never as full.

## Install

Download the latest `.dmg` from [Releases](../../releases/latest) and drag Tidemark to Applications. Requires macOS 15 or later; macOS 26 gives you the Liquid Glass look.

## Use

- **Click** the orb to open or close the dashboard. **Option-click** or **right-click** pins it.
- **Drag** the orb to move it to another edge. If it goes missing, use **Show Companion** or **Reset Position** in the menu bar item.
- Open Settings with <kbd>⌘</kbd><kbd>,</kbd> to set a global shortcut, choose which accounts appear, and change how quota and resets are displayed.

## Data and privacy

Tidemark reads `~/.claude`, `~/.codex`, and `~/.cc-switch` and never changes them. By default it makes no network requests.

**Live Usage** (off by default) asks Claude and Codex for current quota using the sign-ins you already have. Turn it off to use local readings only.

Tidemark detects Claude accounts managed by CC Switch automatically. With Live Usage on, Claude Code refreshes each account's quota without switching your active login. Tidemark never reads Claude credentials.

For Codex accounts you aren't using, sign in under Settings > Accounts and Tidemark keeps their quota current on its own. Otherwise it saves a copy of the access token Codex uses, which works for about 10 days after it was issued. Both stay in your Keychain, and Tidemark never renews or changes the sign-ins of Codex or CC Switch.

Usage history needs CC Switch. Quota for Claude Code and your active Codex account also works without it.

**Web dashboard** (off by default) sends plan usage for all visible accounts and your whole usage history to [your own server](Server/README.md). After the first upload, Tidemark sends plans and history changes every five minutes. It resends the full history if the server loses sync. The history has token, cost and request totals by hour, day, app and model name. Hiding an account removes its plan on the next upload, not its tokens from the history. Request logs, email addresses, account IDs and provider credentials stay on your Mac.

In Settings > Web, enter the server's HTTPS address and upload key, then turn on Upload usage. The site uses a separate password. Open pages update automatically. Stopping uploads leaves the last snapshot on the server.

## Build

```sh
make build   # build the app
make run     # build and relaunch
make install # build Release, install to /Applications, and launch
make test    # run engine and data tests
make dmg     # signed, notarized DMG in build/release
make release VERSION=x.y.z   # build and publish a GitHub release
```

Release builds require Node.js 20 or later and `create-dmg` (`npm install --global create-dmg`).
The app is signed and notarized using the developer account signed in to Xcode.
Set `NOTARY_PROFILE` to a `notarytool` keychain profile to notarize and staple the DMG itself.

## License

MIT. See [LICENSE](LICENSE).
