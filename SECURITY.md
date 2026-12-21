# Security Policy

## Reporting a vulnerability

Please **do not** report security vulnerabilities in public GitHub issues.

Use [GitHub Private Vulnerability Reporting](https://github.com/JS-banana/Neko/security/advisories/new) to report issues confidentially. Include reproduction steps and affected versions, and avoid attaching real API keys, session logs, or personal paths.

## Security & privacy model

Neko is designed as a local-first macOS menu bar utility:

- **Local data only.** No Neko account, telemetry, or cloud sync. The local SQLite index (`usage-v4.sqlite`) excludes conversation text, and system vitals stay in memory only.
- **Explicit network access.** Local usage refresh works offline. Quota and balance checks run on request or on a schedule you authorize when connecting an account. A one-time check does not enable background access. You can revoke access in the account menu. Neko stores API keys in macOS Keychain, bound to the configured HTTPS endpoint. Requests disallow redirects, cookies, and URL caches.
- **Isolated updates.** The main app enables Hardened Runtime and library validation and does not link Sparkle. Only the separate Update helper loads Sparkle under explicit library load constraints, and updates verify the Ed25519-signed appcast and ZIP signature before extraction. See [Updates & signing](docs/UPDATES.md) (中文) for details.
- **Release approval.** Code changes on `main` prepare an unpublished draft. Only a maintainer publishes a release. The feed workflow compares the public DMG, ZIP, release manifest, and checksums with the successful main build before signing the update feed. Only its signing step receives the Sparkle key from the `release` environment restricted to `main`.
- **Distribution signature.** Current builds are ad-hoc signed and not notarized by Apple. Verify downloads with `SHA256SUMS` from the [official GitHub Releases](https://github.com/JS-banana/Neko/releases) before opening.
