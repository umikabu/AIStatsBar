# Changelog

All notable changes to **AIStatsBar** are documented in this file.
The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [1.1.1] - 2026-12-30

### Added
- **Full provider cost coverage:** `LocalUsageCostScanner` now scans **Antigravity** transcripts (splitting spend between the **Gemini** and **Claude & GPT** pools), separates Claude-routed third-party models (**Z.AI** GLM, DeepSeek, Moonshot, MiniMax) from Claude's totals onto their own provider cards, scans **Gemini CLI** sessions and managed `CLAUDE_CONFIG_DIR` / `CODEX_HOME` profiles, surfaces API-reported spend for **OpenRouter**, and displays `$0.00 (30d)` on healthy provider cards without recent local usage.

### Fixed
- **Consistent popover card widths:** Enforced overlay scrollbars across the popover, side panel, and provider list so scrollable views (such as the **All** tab and **Settings**) no longer reserve a 17 pt scrollbar track that made cards narrower than single-provider tabs.
- **Popover top anchoring when switching views:** Switching between the All tab, single-provider tabs, Add Account, Manage Providers, and Settings now keeps the menu bar popover pinned beneath the menu bar at the new screen's height instead of clipping vertically or drifting downward. Packaged builds now link against the active macOS SDK so macOS 26+ Liquid Glass window chrome and native resizing remain enabled, while macOS 14–15 and compatibility builds keep the popover top-anchored during layout changes.
- **Account tags on stand-in surfaces:** Wherever one account stands in for its provider — the provider filter tab, the pinned-provider picker, the detail panel header, and single-account cards — a custom API-key or OAuth account now shows its user tag ("Z.AI Pro") instead of a generated config name ("Z.AI (Account 2)"). Untagged accounts keep the configured name, built-in provider tabs are unchanged, and the detail panel and the card header no longer repeat the tag beside the new title.
- **No silent account swap while a fetch fails:** While its quota fetch fails, the selected account stays visible instead of silently switching to a healthy sibling — marked as errored on the provider card and tab, and still named in the pinned-provider picker. A provider whose accounts all fail stays hidden and is never offered as a pin, and the unavailable-provider count only counts accounts that are actually hidden.

## [1.1.0] - 2026-12-27

### Added
- **First-launch setup:** Three short steps show the permissions AIStatsBar can use and ask for each one when you press **Allow**. Reopen them from **Settings → Permissions**.
- **Homebrew:** Install with `brew install --cask umikabu/tap/aistatsbar`.

### Changed
- **CodexBar is no longer required:** Claude limits come from the official `claude` CLI, Codex limits from `codex app-server`, and cost history from local transcripts. A slow or failed CLI call keeps the last reading for up to 30 minutes instead of showing an error.
- **Import from CodexBar** is now a one-time copy of saved API keys into the Keychain. AIStatsBar never runs the `codexbar` command.
- Limits no longer wait for the cost scan, and **Refresh** always queries the CLIs again.

### Removed
- CodexBar-backed quotas for providers AIStatsBar can't query itself, and CodexBar token accounts.

### Fixed
- macOS permission dialogs no longer appear on their own. Background refreshes skip Keychain items and guarded folders (Documents, Desktop, Downloads, iCloud Drive, external disks) until you allow them.
- Local builds are signed with the developer certificate on the Mac when there is one, so macOS keeps permissions across rebuilds.
- The provider list in **Manage Providers** shows whole rows instead of cutting the last one in half.
- Corrected catalog prices for Claude Fable 5.2 cache reads and several GPT-5.x / GPT-6 models; 1-hour cache writes are priced separately.

## [1.0.2] - 2026-12-23

### Added
- **Multi-Provider 5h Menu Bar Strip:** Track up to 6 selectable/reorderable providers side-by-side (`Logo + Ring`, `Provider Logo`, or `Concentric Ring`) with optional per-provider reset countdowns and live context percentage (`ctx XX%`).
- **4-Layer MCP Metadata Descriptions:** Automatically resolve concise descriptions for MCP servers and tools from Antigravity `instructions.md` and lazy tool schemas, plugin manifests, local `package.json`, and `catalog.json` fallbacks.
- **Standalone `umikabu` Organization Release & Showcase:** Migrated bundle identifier (`com.umikabu.aistatsbar`), Keychain service, OTA catalog endpoints, Homebrew Cask formula, and interactive product site under `umikabu/AIStatsBar`.

### Fixed
- Sanitize inherited proxy environment variables (`HTTP_PROXY` / `HTTPS_PROXY` / `ALL_PROXY`) and retry `agy` CLI execution directly when proxy tunneling fails.

## [1.0.1] - 2026-12-07

### Added
- **Parametric Model & Pricing Catalog (`catalog.json`) + 15-Day OTA Sync:** Automatically fetches schema-validated, credential-free HTTPS catalog updates (`0600` cache) alongside lightweight GitHub Releases update checks.
- **Consistent `umikabu` Footer:** Added developer signature footer across Quotas, Add Account, Provider Manager, and Settings pages.
- **Release Packaging & Notarization Support:** Added Apple Privacy Manifest (`PrivacyInfo.xcprivacy`), Hardened Runtime / MAS entitlements, `build-app.sh`, `package-release.sh`, and Homebrew cask templates.

## [1.0.0] - 2026-12-07

### Added
- **Apple-Native Liquid Glass Design System:** Shared `DS` tokens and `GlassComponents` with native macOS 26 `NSGlassEffectView` floating panels, `GlassSegmentedControl` selection lenses, and macOS 14–15 translucent fallbacks.
- **Security Hardening:** Atomic `ThisDeviceOnly` Keychain storage, IPv4 `127.0.0.1` loopback OAuth 2.0 PKCE with constant-time `state` checks, ephemeral `URLSession`, HTTPS redirect enforcement, and `0700`/`0600` symlink-safe CLI profile management.
- **Size & Runtime Optimization:** Release `-Osize -dead_strip`, symbol stripping, 96px icon downsampling, bounded `NSCache` image decoding, and cooldown-throttled local scanners.

## [0.1.0-beta.2] - 2026-12-04

### Added
- **Source Control Hub & Branch DAG:** Auto-discovers local git repositories from AI sessions (deduplicating linked worktrees), renders a SwiftUI `Canvas` commit DAG, and attributes commit origins across 4 layers (trailers, signatures, session SHA correlation, local CLI).
- **MCP & Built-in Tools Activity Hub:** Scans Claude, Antigravity, and deduplicated Codex JSONL/SQLite history for MCP server calls and semantic built-in tool categories (`Shell`, `Files`, `Web`, `Agents`).
- **Hover Cost Analytics & Conversations Popover:** `This Session | Day | Week | Month` multi-model bar charts (`Tokens | Cost`), `Avg $/day`, `$/1M`, project totals, and per-conversation drilldowns.

## [0.1.0-beta.1] - 2026-12-03

### Added
- Initial macOS 14+ menu bar release tracking **Antigravity**, **Claude**, **Codex**, **Z.AI**, **Kimi / Moonshot**, and **115+ CodexBar / Direct API & OAuth providers** with concentric double rings, sustainable pace markers, live service status feeds, and multi-account switching.
