# GitHub PR Menu Bar

A quiet, native macOS menu bar app for human-first pull request management — cutting through bot noise, summarizing reviews, and alerting you only when a real person needs your attention.

<p align="center">
  <img src="docs/screenshots/inbox_light.png" width="300" alt="Inbox view in Light Mode" />
  &nbsp;&nbsp;
  <img src="docs/screenshots/mine_expanded_dark.png" width="300" alt="Mine view with expanded review summary in Dark Mode" />
</p>

## Why GitHub PR Menu Bar?

Modern repositories — especially with coding agents and CI pipelines — generate dozens of automated PR comments on every commit. GitHub PR Menu Bar keeps your menu bar calm and actionable:

- **Human-first Inbox:** Surface new human comments, thread replies, review requests, approvals, and change requests in one chronological feed.
- **3-class Bot Filtering:** Automatically separates **Automation** (`github-actions`, `dependabot`, `renovate`, `vercel`, etc. — hidden by default), **AI Reviewers** (`coderabbitai`, `cursor`, `claude`, `copilot`, `gemini-code-assist`, etc. — collapsed into a compact rollup), and **Humans**. Reclassify any account from Settings › Bots.
- **Instant Review Summaries:** Press `Space` on any PR to see reviewer verdicts, unresolved thread counts, the latest human comment with a jump link, AI review counts, and hidden bot comments — zero API keys required. On macOS 26+, an optional **Summarize** button uses Apple's on-device Foundation Models for a one-sentence summary.
- **Native macOS Notifications:** Coalesces rapid events per PR over 2 minutes, stacks notifications by PR, respects macOS Focus modes and custom quiet hours, and supports **Open**, **Mark read**, and **Mute PR** actions directly from the banner.
- **Public, Private, and Enterprise Repos:** Works across personal repos, private organization repos, GitHub Enterprise Server, and any external public repository you want to watch by URL.
- **Fast GraphQL Sync:** Fetches PRs, review threads, comments, author types, and combined CI status rollups in a single GraphQL query instead of dozens of REST requests.

---

## Install

### Option 1: One-Line Installer (macOS 13+)

Downloads the latest GitHub Release (or builds locally with Xcode if no release archive is published yet) and installs to `/Applications/GitHubPRMenuBar.app`:

```bash
curl -fsSL https://raw.githubusercontent.com/pyus13/github-menu-bar-app/main/install.sh | bash
```

### Option 2: Download DMG from GitHub Releases

1. Download the latest `GitHubPRMenuBar-v*.dmg` from [Releases](https://github.com/pyus13/github-menu-bar-app/releases).
2. Open the DMG and drag **GitHubPRMenuBar.app** into **Applications**.
3. Launch **GitHubPRMenuBar** from Applications (on first open of an unsigned build, right-click → **Open**).

### Option 3: Build from Source

Requires macOS 13+ and Xcode 15+:

```bash
git clone https://github.com/pyus13/github-menu-bar-app.git
cd github-menu-bar-app
./build_dmg.sh
cp -R ./build/Build/Products/Release/GitHubPRMenuBar.app /Applications/
open /Applications/GitHubPRMenuBar.app
```

---

## First Run (3 Short Steps)

1. **Sign in**
   - **GitHub CLI (`gh`) — 1 click:** If you are already signed in with `gh auth login`, the app detects your active session automatically and imports your token into the macOS Keychain.
   - **Personal Access Token (PAT):** Paste a classic or fine-grained token (`repo` for private + public repos, or `public_repo` for public only, plus `read:user`).
   - **GitHub Enterprise:** Click **GitHub Enterprise…** to point at your self-hosted GitHub hostname.
2. **Repository access**
   - Inspect every personal account and organization your token can see, along with repo counts.
   - Add any public repository you don't belong to by pasting its GitHub URL (`https://github.com/owner/repo`) or `owner/repo`.
3. **Notifications**
   - Preview a live notification banner, pick which human events should alert you, and grant macOS notification permission right when you're ready.

---

## Public vs. Private Repositories

| Use Case | Recommended Auth | Required Access |
|---|---|---|
| Personal + Private Org Repos | **GitHub CLI (`gh`)** or Classic PAT | `repo`, `read:user`, `read:org` |
| Scoped Private Repos | Fine-grained PAT | Pull requests (Read), Contents (Read), Commit statuses (Read) |
| Public Repositories Only | Fine-grained PAT or Classic PAT (`public_repo`) | Add any external repo in **Settings › Accounts › Watched Public Repositories** |

> **Org not listed?** If an organization's private repositories do not appear, check that **SSO authorization** is enabled for your token on GitHub (`Settings → Developer settings → Personal access tokens → Configure SSO`), or ask an org admin to approve the app.

---

## Notifications & Bot Noise Control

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

- **2-minute coalescing:** Multiple comments on the same PR within 2 minutes combine into a single summary banner (e.g., *"alice and bob left 5 updates on #3021"*).
- **Quiet hours & Focus:** Configure quiet hours in **Settings › Notifications**; macOS Focus modes are respected automatically.
- **Per-PR Mute:** Right-click any PR row (or use the notification action) to mute noisy PRs.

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
| `⌘,` | Open Settings window |
| `Esc` | Clear filter or close popover |

---

## Privacy & Security

- **Keychain storage:** Your GitHub token (and optional Slack webhook) is stored exclusively in your macOS Keychain.
- **Direct to GitHub:** The app talks directly to GitHub's GraphQL and REST APIs (`api.github.com` or your Enterprise host). There is no intermediary backend, analytics, or telemetry.
- **On-device summaries:** Review summaries are computed locally from GitHub metadata, and optional prose summaries run entirely on-device using Apple's Foundation Models (macOS 26+).
- **Opt-in diagnostics:** Debug logging is off by default and writes only to `~/Library/Logs/GitHubPRMenuBar/debug.log` when enabled in **Settings › Advanced**.

---

## Releasing & Optional OAuth Device Flow

- **OAuth Device Flow (optional):** To bundle a GitHub OAuth App for Device Flow sign-in, register an OAuth App on GitHub with Device Flow enabled and set `GITHUB_OAUTH_CLIENT_ID` in [`Config/OAuthConfig.xcconfig`](Config/OAuthConfig.xcconfig) before building. When left blank, the app hides Device Flow and presents GitHub CLI (`gh`) import and Personal Access Token sign-in cleanly.
- **Automated Releases:** Tagging a version (e.g., `git tag v2.0.0 && git push origin v2.0.0`) triggers [`.github/workflows/release.yml`](.github/workflows/release.yml), which builds a Universal (`arm64` + `x86_64`) macOS app, packages `.dmg` and `.zip` artifacts with SHA-256 checksums, and publishes a GitHub Release automatically.

## License

MIT
