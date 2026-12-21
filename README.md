<div align="center">
  <img src="App/Resources/Assets.xcassets/AppIcon.appiconset/icon_256x256.png" width="88" alt="Neko app icon">
  <h1>Neko</h1>
  <p><strong>English</strong> · <a href="README.zh.md">简体中文</a></p>
  <p>Track AI coding tokens, API costs, quotas, and Mac vitals from your menu bar.</p>
  <p>
    <a href="https://github.com/JS-banana/Neko/releases/latest"><strong>Download for Mac</strong></a> ·
    <a href="CHANGELOG.md">Changelog</a>
  </p>
  <p><sub>macOS 15+ · Apple silicon &amp; Intel · Simplified Chinese UI · MIT License</sub></p>
</div>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/readme/hero-dark.png">
  <img src="docs/images/readme/hero-light.png" alt="Composite showcase of Neko on macOS showing three panels: the menu bar status item at top right, the quick popover descending below it, and the main usage dashboard on the left">
</picture>

<p align="center"><sub>
  <a href="docs/images/readme/overview.png">Dashboard</a> ·
  <a href="docs/images/readme/overview-dark.png">Dark</a> ·
  <a href="docs/images/readme/menu.png">Popover</a> ·
  <a href="docs/images/readme/limits.png">Quotas</a> ·
  <a href="docs/images/readme/activity.png">Activity</a> ·
  <a href="docs/images/readme/system.png">System</a> ·
  Sample data from a development build
</sub></p>

## Usage & costs

Neko automatically reads local logs from Claude Code, Codex, Antigravity CLI, Pi, DeepSeek Harness, ZCode, Kimi Code, OpenCode, Hermes Agent, and WorkBuddy, and imports CSV or JSON exports from Cursor under **Settings → Local Usage** (设置 → 本机用量).

- **Smart refresh.** Batches local file changes automatically and reconciles all sources every 30 minutes, or switch to a fixed interval or manual refresh.
- **Breakdowns & trends.** Filter by date range, tool, or model to see what drove a spike, explore 30-day trends and a 365-day activity heatmap, and export filtered results to CSV.
- **API-equivalent cost estimates.** Honors logged costs when available and estimates the rest using public API rates so you can compare spend across tools. Actual subscription bills may differ.
- **Token & cache insights.** Splits input, output, cache reads/writes, and reasoning tokens so cache hit rates are clear at a glance.

## Quotas & menu bar

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/readme/menubar-cat-dark.gif">
    <img src="docs/images/readme/menubar-cat-light.gif" width="320" alt="Animated menu bar cat assembled from real app frames: glancing sideways while loading on the left, and blinking on click with live quota and network speeds on the right">
  </picture><br>
  <sub>Glances sideways while scanning · Blinks back on click · Respects Reduce Motion</sub>
</p>

Pin your weekly quota and live network speeds beside the black cat in your menu bar — it glances side to side while scanning and blinks back when you click to open the quick popover. Missing quotas and empty usage stay cleanly out of the way.

- **Subscription quotas.** Reads local snapshots for Codex, Claude Code, Claude HUD, and Antigravity CLI, with optional authenticated checks via the official Codex or Antigravity CLI.
- **API balances & plans.** Checks prepaid balances and plan limits for DeepSeek, GLM, and compatible HTTPS endpoints using a saved key or supported environment variable.
- **Live system vitals.** Keeps network speeds steady in the menu bar across brief dropouts or network switches, with 60-second CPU, memory pressure, and network trends in **System** (系统状态).

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/readme/limits-dark.png">
  <img src="docs/images/readme/limits.png" alt="Neko Quotas view showing Codex, Claude Code, and Antigravity subscription limits alongside a DeepSeek API balance">
</picture>

## Local-first & private

- **Everything stays on your Mac.** No account, no telemetry, and no cloud sync. The local index excludes conversation text, and system vitals stay in memory only.
- **Explicit network access.** Local usage refreshes work offline. Approving a quota or balance connection checks immediately and refreshes every 3 minutes by default — adjust the interval or switch to manual in **Settings → Online Quota Refresh** (设置 → 联网额度刷新). Neko never reads other clients’ credential stores.
- **Keychain keys & signed updates.** API keys live in macOS Keychain and are sent only to your chosen HTTPS endpoint. Signed update checks against GitHub are on by default with automatic install off (**Settings → Software Update**, 设置 → 软件更新).

## Install

1. Download the universal DMG from [Releases](https://github.com/JS-banana/Neko/releases/latest), such as `Neko-0.4.0-macOS-universal.dmg`. Open it and drag `Neko.app` to **Applications**. The same installer runs natively on Apple silicon and Intel. If you prefer the ZIP, unzip it first.
2. Open Neko. Because builds are ad-hoc signed, if macOS blocks the first launch, open **System Settings → Privacy & Security** and click **Open Anyway**.

From 0.4.0 onward, `release-manifest.json` lists the build, source commit, supported architectures, signing status, file sizes, and SHA-256 hashes. To check both installers and the manifest, download all four release assets and run `shasum -a 256 -c SHA256SUMS` in that folder.

## Build from source

Requires Xcode and Python 3.9 or later:

```bash
git clone https://github.com/JS-banana/Neko.git
cd Neko
make run
```

The dev build uses a separate bundle ID and index, and skips update checks. See [Architecture & testing](docs/ARCHITECTURE.md) (中文) for tests, previews, and release checks.

[Usage & pricing (中文)](docs/SOURCES.md) · [Issues](https://github.com/JS-banana/Neko/issues) · [Contributing](CONTRIBUTING.md) · [Security](SECURITY.md) · [MIT License](LICENSE)
