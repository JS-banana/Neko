<div align="center">
  <img src="App/Resources/Assets.xcassets/AppIcon.appiconset/icon_256x256.png" width="88" alt="Neko app icon">
  <h1>Neko</h1>
  <p><strong>English</strong> · <a href="README.zh.md">简体中文</a></p>
  <p>Track AI coding tokens, API costs, quotas, and Mac vitals from your menu bar.</p>
  <p>
    <a href="https://github.com/JS-banana/Neko/releases/latest/download/Neko-macOS.zip"><strong>Download for Mac</strong></a> ·
    <a href="https://github.com/JS-banana/Neko/releases/latest">Releases</a> ·
    <a href="CHANGELOG.md">Changelog (中文)</a>
  </p>
  <p><sub>macOS 15+ · Apple silicon &amp; Intel · Simplified Chinese UI · MIT License</sub></p>
</div>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/readme/overview-dark.png">
  <img src="docs/images/readme/overview.png" alt="Neko usage dashboard showing today’s token usage, estimated API costs, cache hit rate, per-tool breakdown, and 30-day trend">
</picture>

<p align="center"><sub>
  <a href="docs/images/readme/overview.png">Light</a> ·
  <a href="docs/images/readme/overview-dark.png">Dark</a> ·
  <a href="docs/images/readme/menu.png">Menu bar</a> ·
  <a href="docs/images/readme/activity.png">Activity</a> ·
  <a href="docs/images/readme/system.png">System</a> ·
  Sample data from a development build
</sub></p>

## Usage & costs

Neko automatically reads local logs from Claude Code, Codex, Antigravity CLI, Pi, DeepSeek Harness, ZCode, Kimi Code, OpenCode, Hermes Agent, and WorkBuddy, and imports CSV or JSON exports from Cursor under **Settings → Local Usage** (设置 → 本机用量).

- **Breakdowns & trends.** Filter by date range, tool, or model to see what drove a spike, review 30-day trends and a 365-day activity heatmap, and export filtered results to CSV.
- **API-equivalent cost estimates.** Honors logged costs when available and estimates the rest using public API rates so you can compare spend across tools. Actual subscription bills may differ.
- **Token & cache insights.** Splits input, output, cache reads/writes, and reasoning tokens so cache hit rates are clear at a glance.

## Quotas & menu bar

![Neko Quotas view showing Codex, Claude Code, and Antigravity subscription limits, a DeepSeek API balance, and the menu bar preview](docs/images/readme/limits.png)

Pin a weekly quota and live network speeds beside the black cat in your menu bar. Click the cat anytime for a compact popover with today’s usage, active quotas, and system vitals.

- **Subscription quotas.** Reads local Codex limits, plus status-line quota updates from Claude Code, Claude HUD, and Antigravity CLI — with optional on-demand checks through the official Codex or Antigravity CLI.
- **API balances & plans.** Queries prepaid balances and plan limits for DeepSeek, GLM, and compatible HTTPS endpoints on request.
- **Live system vitals.** Shows upload and download speeds in the menu bar and 60-second CPU, memory, and network trends in **System** (系统状态).

## Local-first & private

- **Everything stays on your Mac.** No account, no telemetry, and no cloud sync. The local index excludes conversation text, and system vitals stay in memory only.
- **Offline by default.** Refreshing usage never touches the network. Official CLIs or API endpoints are contacted only when you explicitly request a check.
- **Keychain keys & signed updates.** API keys live in macOS Keychain and are sent only to the HTTPS endpoint you configure. Signed update checks against GitHub are on by default with automatic install off (**Settings → Software Update**, 设置 → 软件更新).

## Install

1. Download [`Neko-macOS.zip`](https://github.com/JS-banana/Neko/releases/latest/download/Neko-macOS.zip) from the [latest release](https://github.com/JS-banana/Neko/releases/latest), unzip it, and drag `Neko.app` into **Applications**.
2. Open Neko. Builds are ad-hoc signed and not yet notarized by Apple — if macOS blocks the first launch, follow [Apple’s guide](https://support.apple.com/102445) to approve it.

To verify the archive first, save [`SHA256SUMS`](https://github.com/JS-banana/Neko/releases/latest/download/SHA256SUMS) in the same folder and run `shasum -a 256 -c SHA256SUMS`. Upgrading from TokenScope or 0.3.0? See the [update guide](docs/UPDATES.md) (中文).

## Build from source

Requires Xcode and Python 3.9 or later:

```bash
git clone https://github.com/JS-banana/Neko.git
cd Neko
make run
```

The dev build uses a separate bundle ID and index, and skips update checks. See [Architecture & testing](docs/ARCHITECTURE.md) (中文) for tests, previews, and release verification.

---

Docs (中文): [Usage & pricing](docs/SOURCES.md) · [Architecture & testing](docs/ARCHITECTURE.md) · [Updates & signing](docs/UPDATES.md) · [Changelog](CHANGELOG.md)

[Contributing](CONTRIBUTING.md) · [Security](SECURITY.md) · [MIT License](LICENSE) · [Third-party notices](App/Resources/ThirdPartyNotices.txt)
