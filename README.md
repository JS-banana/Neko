# Neko

<img src="App/Resources/Assets.xcassets/AppIcon.appiconset/icon_256x256.png" align="right" width="80" alt="Neko’s black cat">

English · [简体中文](zh.md)

Keep an eye on your weekly Codex quota from your Mac’s menu bar. Click the cat to compare today’s token usage and estimated API costs across 11 coding tools.

**[Download for Mac](https://github.com/JS-banana/Neko/releases/latest/download/Neko-macOS.zip)** · [Checksum](https://github.com/JS-banana/Neko/releases/latest/download/SHA256SUMS) · [Install](#install)<br>
macOS 15 or later · Apple silicon and Intel · Simplified Chinese interface

<picture>
  <source media="(max-width: 540px)" srcset="docs/images/menu.png">
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/overview-dark.png">
  <img src="docs/images/overview.png" alt="Today’s token usage and estimated costs for Codex, Claude Code, and Antigravity CLI in Neko">
</picture>

[Menu bar](docs/images/menu.png) · [Dashboard](docs/images/overview.png) · Sample data from a development build

## Install

1. Save `Neko-macOS.zip` and `SHA256SUMS` in the same folder. In Terminal, run `shasum -a 256 -c SHA256SUMS` from that folder.
2. Once you see `Neko-macOS.zip: OK`, unzip the archive and drag `Neko.app` to Applications. Check for an unrelated app with the same name before replacing anything.
3. Open Neko. The app has an ad hoc signature and hasn’t been notarized by Apple. If macOS blocks it, [review Apple’s guidance](https://support.apple.com/102445) and proceed only if you trust the download.

## What Neko tracks

Neko reads local usage records from Codex, Claude Code, Antigravity CLI, Pi, DeepSeek Harness, ZCode, Kimi Code, OpenCode, Hermes Agent, and WorkBuddy. For Cursor, import a CSV or JSON export under Settings → Local Usage (设置 → 本机用量).

- **Token usage.** Smart refresh groups local file changes over three seconds and reconciles all sources every 30 minutes. Choose a different interval or manual refresh under Local Usage. Pick a day to see the tools and models behind a spike, then export the filtered results as CSV.
- **API costs.** Neko uses recorded costs when available and estimates the rest at API rates. If some requests have no price, Neko marks the total with `≥` and still counts every token. Your subscription bill may differ.
- **Quotas.** Open 额度 → ＋ in the main window to find local clients. Connect Codex or Antigravity to query the account signed in to the official CLI. Claude Code and Claude HUD use local snapshots. DeepSeek and GLM support balance or plan checks.
- **System activity.** Check network speeds in the menu bar or open 系统状态 for the last 60 seconds of CPU, memory, and network activity. The memory graph shows usage by height and current pressure by color. Teal means normal, amber means warning, and coral means critical.

The menu bar and popover hide missing quotas and usage. Once a network speed appears, it keeps its place through brief interruptions and network changes. The cat glances from side to side while Neko loads data, unless Reduce Motion is on. Hover over today’s usage for an explanation of the token count and dollar estimate.

## Privacy and network access

No Neko account is required. Usage data, imports, and quota snapshots stay on your Mac. The index excludes conversation text. System monitoring keeps only recent, system-wide readings in memory.

Local usage refresh works offline. Approving a connection allows Neko to check quotas immediately and refresh them through the official CLI or the selected HTTPS endpoint. Under 设置 → 联网额度刷新, choose manual refresh or an interval of 1, 3, 5, 10, or 15 minutes. The default is 3 minutes. Neko keeps your existing choice when you upgrade. A previous connection or a one-time check does not grant background access.

When you confirm an API connection, Neko saves the key in Keychain. For DeepSeek and GLM you can select a supported environment variable visible to Neko instead of pasting a key. Finder may not inherit your shell variables. Neko does not read other clients’ credential stores. [Supported sources and limitations](docs/SOURCES.md)

Neko checks GitHub for signed updates by default. Automatic installation is off. You can change both settings under Software Update (设置 → 软件更新).

## Upgrading

- **Neko 0.3.0.** An in-app update keeps the filename `Neko Monitor.app`. To rename it, quit Neko and check that the folder doesn’t already contain `Neko.app`.
- **TokenScope.** Quit TokenScope and install Neko manually. Neko copies missing settings, accounts, Cursor imports, and quota snapshots, then rebuilds the index. It leaves the original data intact. Approve each API key transfer in 额度.

If you move or rename the app, copy the status line command again for Claude Code or Antigravity CLI.

## Build from source

Install the full Xcode app and Python 3.9 or later, then run `make run` from the repository root. The development build uses a separate index and skips update checks.

To contribute, enable the hook with `git config --local core.hooksPath .githooks`. Write [Conventional Commits](https://www.conventionalcommits.org/en/v1.0.0/) in English, for example `fix(menu): refresh the weekly quota`. Run `make check` before submitting changes. Use synthetic data in tests and bug reports.

Docs in Chinese · [Usage and pricing](docs/SOURCES.md) · [Build and testing](docs/ARCHITECTURE.md) · [Updates and signing](docs/UPDATES.md) · [Changelog](CHANGELOG.md)

[MIT license](LICENSE) · [Third-party notices](App/Resources/ThirdPartyNotices.txt)
