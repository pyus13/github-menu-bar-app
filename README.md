<div align="center">

![GitHub PR Menu Bar — Your PRs, minus the noise. The Inbox shows teammate feedback with five bots hidden.](docs/assets/banner.png)

# GitHub PR Menu Bar

**A quiet, native macOS menu bar app for human-first pull request management.**  
Filter out bot noise, summarize reviews at a glance, and get notified only when a real person needs you.

[![Build](https://github.com/pyus13/github-menu-bar-app/actions/workflows/ci.yml/badge.svg)](https://github.com/pyus13/github-menu-bar-app/actions/workflows/ci.yml)
![macOS 13+](https://img.shields.io/badge/macOS-13%2B-4338CA?logo=apple&logoColor=white)
![SwiftUI](https://img.shields.io/badge/SwiftUI-Native-F97316?logo=swift&logoColor=white)
[![License: MIT](https://img.shields.io/badge/License-MIT-4338CA)](LICENSE)
[![Releases](https://img.shields.io/github/v/release/pyus13/github-menu-bar-app?label=Release&color=4338CA)](https://github.com/pyus13/github-menu-bar-app/releases)

<br />

<img src="docs/screenshots/inbox_light.png" width="300" alt="Inbox view in Light Mode" />
&nbsp;&nbsp;&nbsp;
<img src="docs/screenshots/mine_expanded_dark.png" width="300" alt="Mine view with expanded review summary in Dark Mode" />

</div>

---

## Highlights

- **Human-First Inbox** — Groups activity to one row per PR with Mail-style unread dots, surfacing real human comments, thread replies, review requests, approvals, and change requests in chronological order.
- **3-Class Bot Filtering** — Separates **Automation** (`github-actions`, `dependabot`, `renovate`, `vercel`, etc. — hidden by default), **AI Reviewers** (`coderabbitai`, `cursor`, `claude`, `copilot`, `gemini-code-assist`, etc. — rolled up cleanly), and **Humans**. Reclassify any account in **Settings › Bots**.
- **Instant Review Summaries** — Press `Space` on any PR to inspect human reviewer verdicts, unresolved thread counts, the latest human comment with a jump link, AI review counts, and hidden bot comments — no API keys required. On macOS 26+, an optional **Summarize** button generates a one-sentence prose summary on-device with Apple Foundation Models.
- **Calm Native Notifications** — Uses `UNUserNotificationCenter` with 2-minute per-PR coalescing, thread stacking, macOS Focus mode & quiet-hours support, and **Open**, **Mark read**, and **Mute PR** actions directly from the banner.
- **Public, Private & Enterprise Repos** — Works with personal repos, private organizations, GitHub Enterprise Server, and external public repositories you watch by URL.
- **Fast GraphQL Sync** — Fetches PRs, review threads, comments, author types (`User` vs `Bot`), and combined CI check rollups in a single GraphQL query with an offline cache.
- **100% Native macOS** — Pure SwiftUI + AppKit, zero third-party dependencies, full Light/Dark vibrancy, keyboard navigation, and VoiceOver support.
- **Built-In Auto-Updates** — Checks GitHub Releases automatically, notifies you with a quiet inline update banner, verifies SHA-256 checksums, and updates & relaunches in one click (or silently in the background when enabled).

---

## Installation

### Quick Install (One-Liner)

Downloads the latest GitHub Release (or builds locally with Xcode if no release is published yet) and installs to `/Applications/GitHubPRMenuBar.app`:

```bash
curl -fsSL https://raw.githubusercontent.com/pyus13/github-menu-bar-app/main/install.sh | bash
```

### Download from GitHub Releases

1. Download the latest `GitHubPRMenuBar-v*.dmg` from [Releases](https://github.com/pyus13/github-menu-bar-app/releases).
2. Open the DMG and drag **GitHubPRMenuBar.app** into **Applications**.
3. Launch **GitHub PR Menu Bar** from Applications.

> **First launch on macOS 15+ (unsigned builds):** Double-click **GitHubPRMenuBar.app** once, dismiss the Gatekeeper dialog, then open **System Settings › Privacy & Security** and click **Open Anyway**.

### Build from Source

Requires macOS 13+ and Xcode 15+:

```bash
git clone https://github.com/pyus13/github-menu-bar-app.git
cd github-menu-bar-app
./build_dmg.sh
cp -R ./build/Build/Products/Release/GitHubPRMenuBar.app /Applications/
open /Applications/GitHubPRMenuBar.app
```

---

## First Run

Setup takes under a minute in three steps:

1. **Sign in**
   - **GitHub CLI (`gh`) — 1 click:** Automatically detects your active `gh auth login` session and imports the token into the macOS Keychain.
   - **Personal Access Token:** Supports Classic (`repo` or `public_repo` + `read:user`) and Fine-grained PATs.
   - **GitHub Enterprise:** Point to any self-hosted GitHub Enterprise hostname.
2. **Repository access**
   - Inspect every personal account and organization visible to your token with repo counts.
   - Watch any external public repository by pasting its URL (`https://github.com/owner/repo`) or `owner/repo`.
3. **Notifications**
   - Preview a live notification banner, choose which human events notify you, and grant macOS notification permission when ready.

### Public vs. Private Repositories

| Setup | Recommended Auth | Required Access |
|---|---|---|
| Personal + Private Org Repos | **GitHub CLI (`gh`)** or Classic PAT | `repo`, `read:user`, `read:org` |
| Scoped Private Repos | Fine-grained PAT | Pull requests (Read), Contents (Read), Commit statuses (Read) |
| Public Repositories Only | Fine-grained PAT or Classic PAT (`public_repo`) | Add any repo in **Settings › Accounts › Watched Public Repositories** |

> **Organization repos missing?** Make sure **SSO authorization** is enabled for your token (`GitHub Settings → Developer settings → Personal access tokens → Configure SSO`), or ask an organization admin to approve access.

---

## Notifications & Bot Control

| Event | Default |
|---|---|
| Human comments on your PR | **On** |
| Replies in a review thread you're in | **On** |
| Human requests your review | **On** |
| Your PR is approved or changes requested | **On** |
| CI checks fail on your PR | Off |
| Your PR is merged | Off |
| AI reviewer finishes reviewing | Off |
| Automation accounts (`github-actions`, `dependabot`, etc.) | **Never** |

Events on the same PR arriving within 2 minutes are coalesced into a single notification (e.g., *"alice and bob left 4 updates on #3021"*). Right-click any PR row to mute noisy PRs, copy the PR URL, or copy `gh pr checkout <number>`.

---

## Keyboard Shortcuts

| Shortcut | Action |
|---|---|
| `⌘1` / `⌘2` / `⌘3` | Switch between **Inbox**, **Review**, and **Mine** |
| `↑` / `↓` | Move selection through pull requests |
| `Return` | Open selected PR or comment in your browser |
| `Space` | Expand or collapse inline review summary |
| `⌘F` | Filter PRs by title, repository, author, or `#number` |
| `⌘R` | Refresh pull requests |
| `⌘⇧A` | Mark all Inbox items read |
| `⌘,` | Open Settings |
| `Esc` | Clear filter or close popover |

---

## Privacy & Security

- **Keychain only:** Tokens and optional webhooks stay in your macOS Keychain.
- **Direct to GitHub:** Talks directly to GitHub's GraphQL and REST APIs — no intermediary server, no analytics, no telemetry.
- **On-device summaries:** Structured summaries are computed locally, and optional prose summaries use Apple's on-device Foundation Models (macOS 26+).
- **Opt-in diagnostics:** Debug logging is disabled by default and writes only to `~/Library/Logs/GitHubPRMenuBar/debug.log` when enabled.

See [SECURITY.md](SECURITY.md) for reporting vulnerabilities and [CONTRIBUTING.md](CONTRIBUTING.md) to get involved.

---

## Releasing & Optional OAuth Device Flow

- **OAuth Device Flow (optional):** To enable Device Flow in your own builds, register a GitHub OAuth App with Device Flow enabled and set `GITHUB_OAUTH_CLIENT_ID` in [`Config/OAuthConfig.xcconfig`](Config/OAuthConfig.xcconfig). When blank, Device Flow stays hidden and users sign in via `gh` CLI or PAT.
- **Automated Releases:** Pushing a version tag (e.g., `git tag v2.0.0 && git push origin v2.0.0`) runs [`.github/workflows/release.yml`](.github/workflows/release.yml) to build a Universal (`arm64` + `x86_64`) app, package `.dmg` and `.zip` archives with SHA-256 checksums, and publish a GitHub Release.

---

## License

Released under the [MIT License](LICENSE).
