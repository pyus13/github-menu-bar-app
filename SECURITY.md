# Security Policy

## Credential Storage & Privacy

- GitHub authentication tokens and optional Slack webhooks are stored locally in the macOS Keychain.
- The app communicates directly with GitHub (`api.github.com` or your configured GitHub Enterprise host) over HTTPS.
- No third-party backend, telemetry, or analytics services are used.
- Optional prose review summaries run strictly on-device using Apple Foundation Models (macOS 26+).

## Reporting a Vulnerability

If you discover a security issue, please report it privately using [GitHub Security Advisories](https://github.com/pyus13/github-menu-bar-app/security/advisories/new) rather than opening a public issue. Include steps to reproduce and the affected macOS/app version.
