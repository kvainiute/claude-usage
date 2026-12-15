# Claude Usage

macOS menu bar app for Claude plan limits (5-hour session, weekly) and Claude Code usage across several accounts.

> Unofficial and not affiliated with or endorsed by Anthropic. Plan limits come from undocumented endpoints that Claude Code uses (`api.anthropic.com/api/oauth/usage` and `/profile`); they may change or stop working at any time. Costs are estimates at API rates, not what your plan bills.

## Download

Get the DMG from the [latest release](https://github.com/kvainiute/claude-usage/releases/latest) (macOS 13+) and drag the app to Applications. It isn't notarized, so on first launch right-click it and choose Open, or run `xattr -dr com.apple.quarantine "/Applications/Claude Usage.app"`.

## Build from source

```sh
./scripts/build-app.sh --install   # builds, installs /Applications/Claude Usage.app, writes build/Claude Usage.dmg
swift test
```

Needs Xcode (or the Swift toolchain) to build; the app itself has no runtime dependencies and opens no network ports.

## Usage

The menu bar shows each account's 5-hour usage (orange at 80%, red at 95%). Click for a compact view, right-click for Refresh, Open Dashboard, Edit Accounts, Launch at Login and Quit. `ClaudeUsage --print-limits` prints what the app sees, for debugging.

## Accounts

`~/Library/Application Support/Claude Usage/config.json` lists one entry per Claude Code profile (`CLAUDE_CONFIG_DIR`). `command` is what the app tells you to run when a login expires. Restart the app after editing.

## Data

- Limits: Anthropic's OAuth usage endpoint, at most every `pollMinutes`, backing off when rate-limited. Snapshots in the Application Support folder drive the burn-rate forecast and are shown on launch until the first fetch.
- History: Claude Code's session logs under `<configDir>/projects`, priced at API rates (`Sources/UsageCore/Pricing.swift`).
- Alerts fire at each threshold, when the forecast says you'll hit a limit within `forecastLeadMinutes`, and when a window you were alerted about resets.
- The UI in `web/` is loaded from the app bundle through a private `claude-usage://` scheme.

## License

MIT, see [LICENSE](LICENSE).
