<div align="center">
  <img src="App/Resources/Assets.xcassets/AppIcon.appiconset/icon_256x256.png" width="88" alt="Neko app icon">
  <h1>Neko</h1>
  <p><strong>English</strong> · <a href="README.zh.md">简体中文</a></p>
  <p>Track token usage, estimated API costs, and quotas for your AI coding tools alongside system activity in the Mac menu bar.</p>
  <p>
    <a href="https://github.com/JS-banana/Neko/releases/latest"><strong>Download for Mac</strong></a> ·
    <a href="CHANGELOG.md">Changelog</a>
  </p>
  <p><sub>macOS 15+ · Apple silicon &amp; Intel · English &amp; Simplified Chinese UI · AGPL-3.0 License</sub></p>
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

Neko reads usage records on your Mac from Claude Code, Codex, Antigravity CLI, Gemini CLI, Pi, DeepSeek Harness, ZCode, Kimi Code, OpenCode, Hermes Agent, and WorkBuddy. For Cursor, Neko detects [cached exports](docs/SOURCES.md#导入-cursor) or you can import a CSV or JSON file under **Settings → Local Usage**.

Neko uses a bundled [tokens-core](https://github.com/missuo/tokens) parser for Gemini CLI sessions in `~/.gemini/tmp/*/chats`. Changed sessions share one local helper during a refresh. Parsing works offline without a Tokens account, a separate CLI installation, or uploads.

For Cursor, Neko keeps the largest snapshot of each event in a JSON export. Distinct events in the same export still count separately when their timestamps and token counts match.

- **Smart refresh.** Neko batches file changes, updates usage incrementally, and checks all sources every 30 minutes. It counts a complete log entry only once, even if the final newline arrives later. You can also choose a fixed interval or manual refresh.
- **Upgrading the index.** The first refresh rebuilds the index from available local logs and imports. It keeps the previous index and Cursor imports. Amounts can change when a log includes more precise cache counters.
- **Scan issues.** If a file can’t be read, Neko keeps its last indexed usage. Click the amber folder in the dashboard toolbar to see which sources need attention and retry. Press ⌘R to refresh directly.
- **Breakdowns & trends.** The dashboard opens on today’s usage. Each tool lists its models, requests, costs, and tokens. Click Today to return from another date range without clearing the tool filter. Choose Custom Dates… from the date menu to set a range. CSV exports keep the selected dates and the pricing revision used for those totals. Explore 30-day trends and a 365-day activity heatmap.
- **Share a receipt.** Press ⇧⌘S to capture the dashboard’s selected dates and tools. The Today receipt in the menu bar includes all tools for today. Drag down to tear off the receipt or press Space to skip printing. Click the preview to zoom in. Hide costs or model details, pick a background, then copy the image (⌘C) or text (⇧⌘C), save a PNG (⌘S), or use macOS sharing. To skip printing every time, go to **Settings → Share Receipt**.
- **API-equivalent costs.** Neko uses recorded costs first, then prices from a local copy of OpenRouter and models.dev. Built-in rates cover known models missing from the cache. Estimates use the request time, context size, and recorded cache write durations. DeepSeek peak hours follow UTC weekdays without adjustment for public holidays. Pricing details flag writes with unknown durations. Qwen3 Coder Flash also works offline. If no requests can be priced, Neko shows “—” and leaves the CSV amount blank. Free requests show $0.00. Partial totals include only known costs. The standard API estimate can differ from your provider’s bill.
- **Token breakdown.** Compare input, output, cache reads, cache writes, and reasoning tokens, and check your cache hit rate. Neko recognizes both Codex cache-read field names. DeepSeek Harness calls that reuse a message ID remain distinct when their timestamps or token counts differ.

## Quotas & menu bar

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/readme/menubar-cat-dark.gif">
    <img src="docs/images/readme/menubar-cat-light.gif" width="320" alt="Animated menu bar cat assembled from real app frames: glancing sideways while loading on the left, and blinking on click with live quota and network speeds on the right">
  </picture><br>
  <sub>Glances sideways while scanning · Blinks back on click · Respects Reduce Motion</sub>
</p>

Click the cat to see system activity, quotas, today’s usage, and a seven-day trend. Click Neko to reopen your last page, or the chart button to open today’s dashboard. Refresh reloads local records and checks the approved quotas needed in the popover.

- **Quotas.** One card groups all services. Five-hour and overall weekly limits appear before specialized weekly limits in each group. When a selected window expires, its menu bar reading stays hidden until fresh data arrives.
- **Today and the last seven days.** See today’s token breakdown, costs, and models by tool. Switch between tokens and costs. The chart labels the highest point. Hover for daily values or click a day to see details. Both cards start expanded and can be collapsed independently.
- **Menu bar settings.** Pin any connected service from its detail panel in **Quotas**, or choose the primary reading, optional service icon (off by default), spacing (Compact, Standard, Relaxed), and system sampling in **Settings → Menu Bar**. Pick up to two periods per pinned service (`5h` / `Wk` / `Mo`). Quota styles for the Quotas page and popover live under **Settings → Data & Quotas**. Choose the app language (Follow System, English, or Simplified Chinese) under **Settings → General**. When space is tight, Neko compresses spacing and units before collapsing readings, while network sampling continues every two seconds.

Connect a service in **Quotas → ＋**. Choose which periods appear in the popover and (when pinned) in the menu bar for each service. Turning off **Show Quota** pauses quota collection and both manual and automatic queries. Local usage tracking continues and previous approvals are retained.

- **Subscription quotas.** Read local snapshots from Codex, Claude Code, Claude HUD, and Antigravity CLI. With your approval, Neko can also check the current account through the official Codex or Antigravity CLI.
- **API balances & plans.** Check DeepSeek and GLM balances, GLM Coding Plan limits, or a compatible HTTPS endpoint. DeepSeek and GLM can use a key you enter or a supported environment variable visible to Neko.
- **System activity.** Network speeds keep their place during brief interruptions and network changes. **System** shows 60 seconds of CPU, memory, and network activity. The memory graph shows usage by height and current pressure by color.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/readme/limits-dark.png">
  <img src="docs/images/readme/limits.png" alt="Neko Quotas view showing Codex, Claude Code, and Antigravity subscription limits alongside a DeepSeek API balance">
</picture>

## Local-first & private

- **Local usage history.** Totals reflect the logs and imports on this Mac. Clearing logs can reduce past totals. Neko requires no account and has no telemetry or cloud sync. The local index excludes conversation text. System readings stay in memory.
- **Quota checks.** Local usage refresh works offline. Neko checks a connection when you approve it. Only quotas needed for persistent menu bar readings refresh periodically, every 3 minutes by default. Opening the popover or Quotas page checks the relevant services once and reuses results less than a minute old. Quota queries and system sampling pause during screen lock, user switching, and sleep. Choose a different interval or manual refresh in **Settings → Online Quota Refresh**. A one-time check grants no background access. Neko does not read other clients’ credential stores.
- **Dynamic pricing catalog.** Neko checks for prices at launch and on wake when the cache is at least 6 hours old. Refreshing the dashboard checks again after 5 minutes. To update immediately, use **Settings → Local Usage**. Both sources must return usable prices. If a model or pricing rule disappears unexpectedly, Neko keeps the previous catalog and sync time. Neko recalculates indexed costs without scanning new logs or uploading usage, prompts, or credentials. The last compatible cache stays available offline.
- **Keychain keys & signed updates.** API keys live in macOS Keychain and are sent only to your chosen HTTPS endpoint. Signed update checks against GitHub are on by default with automatic install off (**Settings → Software Update**).

## Install

1. Open the [latest release](https://github.com/JS-banana/Neko/releases/latest). This page describes the main branch. Check the release notes for the features in your download.
2. Open the DMG if offered, or unzip the macOS ZIP. Drag the app to **Applications**. The same build runs natively on Apple silicon and Intel.
3. Open Neko. The app is ad hoc signed and has not been notarized by Apple. If macOS blocks the first launch, verify the source and follow [Apple’s instructions](https://support.apple.com/102445).

For checksums, the release manifest, or migration from TokenScope, see [Installation and updates](docs/UPDATES.md#安装与更新) (中文).

## Build from source

Building from source requires the full Xcode app, Python 3.9 or later, and stable Rust with Cargo. See [Contributing](CONTRIBUTING.md#local-setup) for universal builds.

```bash
git clone https://github.com/JS-banana/Neko.git
cd Neko
make run
```

The development build has its own index and skips software update checks. It still reads local client records. See [Architecture & testing](docs/ARCHITECTURE.md) (中文) for synthetic previews and verification.

[Usage & pricing (中文)](docs/SOURCES.md) · [Issues](https://github.com/JS-banana/Neko/issues) · [Contributing](CONTRIBUTING.md) · [Security](SECURITY.md) · [AGPL-3.0 License](LICENSE)

## License

Copyright © 2026 JS-banana. Neko’s own code is licensed under the [GNU Affero General Public License, version 3 only](LICENSE) (`AGPL-3.0-only`). Versions already released under MIT, including [v0.5.1](https://github.com/JS-banana/Neko/blob/v0.5.1/LICENSE), retain their original license. Bundled third-party materials retain their own licenses and [notices](App/Resources/ThirdPartyNotices.txt). [Build instructions](CONTRIBUTING.md#local-setup) and locked dependency versions are in the corresponding source revision. Official downloads identify that exact revision in the release notes, the release manifest, and the bundled `SourceAndLicense.txt`.
