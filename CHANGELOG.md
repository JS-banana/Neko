# Neko changelog

## 0.5.1

- Share usage receipts from the dashboard using the receipt button, toolbar menu, or ⇧⌘S. Receipts capture the selected dates, drill-down day, tool filter, and primary metric. The Today shortcut in the menu bar shares all tools for today without changing dashboard filters.
- Printing, tear-off, preview, and export share a snapshot of the report from when the receipt opened. Rebuild manually after a background scan or repricing update.
- Hide costs or model details before sharing, switch the primary metric, and choose a background. Hiding costs switches the receipt to tokens and removes dollar amounts from the image, text summary, and VoiceOver description.
- Drag down to tear off the receipt or press Space to skip printing. Click the preview to zoom in, copy the image (⌘C) or text summary (⇧⌘C), save a PNG (⌘S), drag the image out, or use macOS sharing. Turn on Skip Print Animation in Settings → Share Receipt, or let Reduce Motion open the panel directly.
- Receipt cost trends distinguish days with no usage, zero cost, missing prices, and partial pricing. Partial totals include only known costs, and daily-average multipliers are omitted when costs cannot be compared.

## 0.5.0

- Click the menu bar cat to see today's usage and a seven-day trend. Switch between tokens and cost, then click a day to see which tools and models you used.
- Choose a service and up to two quota periods to keep in the menu bar. Other quotas refresh on demand when you open the popover or the Quotas page. A one-time check grants no background access.
- Track Gemini CLI usage offline. Neko reads local session files with a bundled parser. No extra installation or sign-in is needed.
- Neko now updates its price list from OpenRouter and models.dev. If a refresh fails or a pricing tier is incomplete, Neko keeps the last compatible list. Built-in rates are available offline.
- Open cost details to check context tiers, cache charges, and how writes with unknown durations were estimated. Missing prices appear as a dash, free requests show $0.00, and partial totals include only known costs. CSV exports include the pricing revision.
- Neko counts individual Codex responses more accurately, avoids duplicate Cursor events, and retries interrupted Antigravity scans.

Upgrading from 0.4.0? The first refresh rebuilds the usage index from logs and imports still on this Mac. Neko keeps the previous index and your Cursor imports. If you have deleted logs, older requests may be missing from the new totals. More precise cache counts and pricing rules can also change past estimates.

## 0.4.0

- Install Neko from a universal disk image. Open `Neko-0.4.0-macOS-universal.dmg` and drag `Neko.app` to Applications. The same installer runs natively on Apple silicon and Intel Macs. ZIP downloads and in-app updates remain available.
- Both installers include the version and architecture in their filenames. The new `release-manifest.json` records build details and installer hashes. `SHA256SUMS` covers both installers and the manifest.
- The connection picker lists detected clients first. Once you approve a connection, Neko checks Codex or Antigravity quotas immediately through the official CLI. Antigravity's optional status line setup is now in the connection details.
- Online quota checks default to every 3 minutes. Choose 1, 3, 5, 10, or 15 minutes, or refresh manually. The setting applies to all connected accounts. Existing accounts need your approval before background checks begin. DeepSeek and GLM can use API keys from environment variables available to Neko.
- Local usage now refreshes incrementally when log files change. Neko preserves your existing scheduled or manual refresh setting.
- If a Cursor JSON cache is unreadable, Neko uses the matching CSV until the JSON recovers. Empty quota snapshots no longer hide valid readings.
- The menu bar cat glances sideways while loading. The popover hides empty cards, and you can connect services from the main window. Once network speeds appear, they keep their place during missed samples, network changes, and disconnections.
- The memory graph changes color with system pressure. At critical pressure, a subtle halo pulses at the end of the line. Quota bars and rings turn amber below 15% remaining. With Reduce Motion enabled, these cues stay still.

## 0.3.1

- Fixed a crash that could occur when the Mac crossed midnight. Neko also refreshes dates and usage on the main thread after changes to the system clock or time zone.
- New downloads use the filename `Neko.app`. The bundle identifier, local data, and update channel are unchanged.

**Upgrading from 0.3.0.** In-app updates keep the filename `Neko Monitor.app`. To rename it, quit Neko and first check that the same folder contains no other `Neko.app`. For a manual upgrade, quit the old version and keep it until you have confirmed the new one works. If the app path changes, copy the status line commands again for Claude Code or Antigravity.

**Installation.** Requires macOS 15 or later on Apple silicon or Intel. Download `Neko-macOS.zip` and `SHA256SUMS` into the same folder and run `shasum -a 256 -c SHA256SUMS` there. This build is ad hoc signed and has not been notarized by Apple. If macOS blocks the first launch, verify the source and follow [Apple's guidance](https://support.apple.com/102445).

## 0.3.0

**Installation.** Requires macOS 15 or later on Apple silicon or Intel. Download `Neko-macOS.zip` and `SHA256SUMS` into the same folder. Run `shasum -a 256 -c SHA256SUMS` there, then unzip the archive and move `Neko Monitor.app` to Applications. This build is ad hoc signed and has not been notarized by Apple. If macOS blocks the first launch, verify the source and follow [Apple's guidance](https://support.apple.com/102445).

- Renamed TokenScope to Neko. Install Neko manually the first time. Neko copies preferences, account settings, Cursor imports, and quota snapshots while preserving the original directory. Approve key transfers for each account and copy the status line commands again.
- The menu bar shows the remaining weekly Codex quota and upload and download speeds beside the cat by default. Click the cat to see today's usage, other accounts, and system activity.
- Added 60-second CPU, memory, and network graphs that fit together even at the smallest window size. Choose metrics separately for the menu bar and popover, or turn sampling off. Neko respects the system Reduce Motion setting.
- When running under Rosetta, Neko uses the host page size to calculate memory usage and launches the native update helper.
- The dashboard supports 11 clients. The overview and breakdown default to today. The usage trend stacks values by client, and both the trend and token composition default to 30 days with independent date controls. Annual activity and weekly habits stay visible. You can return from a day’s details, and CSV exports use the overview filters.
- Updated the cat icon to fit the macOS icon mask. Fixed overlapping text when switching accounts quickly and grouped CPU and memory readings for VoiceOver.
- Manage accounts on the Quotas page. Pin, pause, resume, or remove accounts and customize which quota periods appear. With your approval, Neko can query the current account through the official local Codex client. Plan names and quota periods come from the provider.
- Cost estimates now account for caching and long-context surcharges per request. Neko distinguishes requests with unknown prices, free requests, and costs recorded in logs. The usage index rebuilds on first launch. When rates change, Neko recalculates estimates using the rates that applied at the time of each event.

## 0.2.1

- Added in-app update checks. Automatic checks are on by default. In Settings, you can turn them off or enable automatic downloads and installation.
- A separate update helper verifies the update feed, app identity, and package signature.
- Install the first version with in-app updates manually. Quit the old app before opening the new one.

## 0.2.0

- Corrected usage counts for Codex compaction responses, copies of branched Pi sessions, and Antigravity CLI checkpoints.
- Added usage tracking for DeepSeek Harness, ZCode, Kimi Code, OpenCode, Hermes Agent, Cursor, and WorkBuddy.
- Added filters for yesterday, custom dates, and monthly views. Compare model usage across clients and inspect how costs were calculated.
- The first launch rescans local usage and preserves the previous index.
