# Security Policy

## Reporting a vulnerability

Please **do not** report security vulnerabilities in public GitHub issues.

Use [GitHub Private Vulnerability Reporting](https://github.com/JS-banana/Neko/security/advisories/new) to report issues confidentially. Include reproduction steps and affected versions, and avoid attaching real API keys, session logs, or personal paths.

## Security & privacy model

Neko is designed as a local-first macOS menu bar utility:

- **Local data only.** No Neko account, telemetry, or cloud sync. The local SQLite index (`usage-v4.sqlite`) excludes conversation text, and system vitals stay in memory only.
- **Explicit network access.** Refreshing usage works offline. Quota or API balance checks run only when you request them. API keys are stored in macOS Keychain bound to the configured HTTPS endpoint; requests disallow redirects, cookies, and URL caches.
- **Isolated updates.** The main app enables Hardened Runtime and library validation and does not link Sparkle. Only the separate Update helper loads Sparkle under explicit library load constraints, and updates verify the Ed25519-signed appcast and ZIP signature before extraction. See [Updates & signing](docs/UPDATES.md) (中文) for details.
- **Distribution signature.** Current builds are ad-hoc signed and not notarized by Apple. Verify downloads with `SHA256SUMS` from the [official GitHub Releases](https://github.com/JS-banana/Neko/releases) before opening.
