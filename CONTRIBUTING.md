# Contributing to AIStatsBar

Thank you for helping improve **AIStatsBar**!

## Development Setup

- **macOS 14.0+** (Sonoma or newer, Apple Silicon recommended)
- **Xcode 16+ / Swift 6.0+**
- **Python 3** (for validating `catalog.json`)

```bash
git clone https://github.com/umikabu/AIStatsBar.git
cd AIStatsBar

# Validate parametric model/pricing/status catalog
python3 Scripts/validate-catalog.py

# Run all unit tests
swift test

# Build & run debug targets
swift build
swift run aistatsbar-cli
```

To build a local standalone `.app` bundle:

```bash
./Scripts/build-app.sh
open ./dist/AIStatsBar.app
```

## Updating Models, Pricing, or Status Feeds

Most non-feature updates belong in [`Sources/AIStatsBarCore/Resources/catalog.json`](Sources/AIStatsBarCore/Resources/catalog.json) (schema defined in [`Catalog/catalog.schema.json`](Catalog/catalog.schema.json)):

1. Keep `schemaVersion` set to `1` and place more specific `matchPatterns` before broader fallback patterns.
2. Never delete historical/retired model entries from `modelPricing` — users' 30-day and full-history local cost logs still reference them.
3. Ensure every URL is strict credential-free `https://`.
4. Validate before opening a PR:

```bash
python3 Scripts/validate-catalog.py --check-urls
swift test
```

## Pull Request Guidelines

- Follow **Conventional Commits** (`feat:`, `fix:`, `docs:`, `chore:`, `refactor:`, `test:`).
- Keep changes focused and modular; add unit tests under `Tests/AIStatsBarCoreTests/` for new parsers, adapters, or catalog rules.
- Never hardcode secrets, local machine paths, or personal identifiers in code or test fixtures.
- Preserve existing security guarantees (Keychain `ThisDeviceOnly` accessibility, IPv4 loopback OAuth state verification, HTTPS validation, zero telemetry).
