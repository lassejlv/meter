# Meter

A SwiftUI menu-bar app for macOS 27 or later. Click the gauge and choose **Connect Claude…** or **Connect ChatGPT…**. A native macOS menu shows your readings once connected. The ring shows the lowest available session balance, or the weekly balance if there are no session limits. Open **Settings…** to manage accounts or refresh.

## Connecting accounts

Install [Claude Code](https://code.claude.com/docs/en/quickstart) or [Codex](https://developers.openai.com/codex/cli/) for the providers you want to use. Meter looks in `~/.local/bin`, `~/.bun/bin`, `~/.npm-global/bin`, Homebrew and `/usr/local/bin`.

- **ChatGPT:** Codex opens the OpenAI authorization flow through its stdio app server. Meter opens the returned URL and waits for the completion notification. If browser login can't start, Codex can return a device code instead. Meter reads `account/read` and `account/rateLimits/read`. These are Codex plan limits, not a count of all ChatGPT messages.
- **Claude:** Claude Code runs `auth login --claudeai` and handles browser authorization. If the CLI needs first-run choices, click **Finish Setup in Terminal…**, complete them in the dedicated workspace, exit Claude Code and click **Refresh**. Meter reads `auth status --json` and the English `/usage` display in a local terminal. A CLI layout change or an unavailable quota can prevent a reading. Meter never estimates a missing percentage.

Meter uses provider-specific CLI profiles in `~/Library/Application Support/dev.lasse.Meter`, not the default terminal profiles. Codex is configured for Keychain storage. Claude Code handles its own credentials. Meter saves only the enabled provider names in defaults, and keeps the displayed account and quota data in memory. It does not use a Meter backend, import browser cookies, or read the credentials of other apps. Disconnect runs the client's logout for Meter's profile.

Usage refreshes every five minutes. Values expire at their reset time or after ten minutes without an update. Hover over a row for the reset date and time.

## Build

Use Xcode 27.2 or newer with Swift 6.4, plus `rsvg-convert` from `librsvg` for the app icon. `build.sh` uses Xcode’s macOS SDK and verifies the linked SDK version before packaging.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
swift test
./build.sh
open dist/Meter.app
```

`METER_CHECK_CLIENTS=1 swift test` also checks both installed CLIs with temporary profiles and stops the Codex sign-in before opening a browser. No live account is required. Set `METER_RENDER_DIR` to an existing directory to export the two SwiftUI test renders.

The local build is ad-hoc signed, not notarized.

## Credits

The Claude and OpenAI marks come from [SVGL](https://svgl.app). The browser connection experience was informed by [OpenUsage](https://github.com/robinebers/openusage/blob/a8eeef7d484dfb3f0c0491231feee566e8eb6a15/Sources/OpenUsage/Services/BrowserProviderLogins.swift). Meter delegates authentication to the official clients instead of implementing their OAuth exchanges.
