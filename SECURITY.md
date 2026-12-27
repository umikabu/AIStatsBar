# Security Policy

**AIStatsBar** is a local-first, zero-telemetry macOS menu bar utility built by **umikabu**.

## Supported Versions

| Version | Supported |
| ------- | --------- |
| `1.0.x` | Yes       |
| `< 1.0` | No        |

## Security Architecture Summary

- **Zero Telemetry:** AIStatsBar collects no analytics, crash pings, or usage telemetry. Network traffic goes strictly to provider APIs you configure, public provider status pages, and optional GitHub Releases / catalog sync endpoints.
- **Permissions:** AIStatsBar reads projects in Documents, Desktop, Downloads, iCloud Drive or external disks only after you press **Allow** for that folder. Background refreshes never open a Keychain or folder dialog.
- **Credential Storage:** API keys and OAuth tokens are stored atomically in the macOS Keychain (`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`, never synced to iCloud Keychain unless explicitly configured by OS policy).
- **Loopback OAuth 2.0 PKCE:** Binds strictly to IPv4 `127.0.0.1` with constant-time `state` verification and hardened HTTP response headers.
- **Transport Hardening:** Ephemeral `URLSession` (`urlCache = nil`, no cookies), strict HTTPS enforcement, HTTPS-to-HTTP redirect blocking, and cross-origin authorization header stripping.
- **Local File & CLI Safety:** Bounded local config/transcript reads, symlink-safe `0700`/`0600` isolated CLI profile writes, and allowlisted CLI login command execution.

## Reporting a Vulnerability

Please **do not** open a public GitHub issue for security vulnerabilities.

Instead, report vulnerabilities privately through GitHub Security Advisories:

- **[Report a Vulnerability](https://github.com/umikabu/AIStatsBar/security/advisories/new)**

Please include:
1. Affected version (`AIStatsBar` version & macOS release).
2. Clear reproduction steps or proof of concept.
3. Potential impact (e.g., credential exposure, local privilege issue, URL validation bypass).

We will acknowledge receipt promptly and coordinate a fix before public disclosure.
