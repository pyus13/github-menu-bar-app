# Contributing

Contributions, bug reports, and ideas are welcome!

## Prerequisites

- macOS 13 or later
- Xcode 15 or later

## Local Development

1. Clone the repository:
   ```bash
   git clone https://github.com/pyus13/github-menu-bar-app.git
   cd github-menu-bar-app
   ```
2. Open `GitHubPRMenuBar.xcodeproj` in Xcode (or build from the command line):
   ```bash
   xcodebuild \
     -project GitHubPRMenuBar.xcodeproj \
     -scheme GitHubPRMenuBar \
     -configuration Debug \
     -derivedDataPath ./build \
     CODE_SIGN_IDENTITY="-" \
     CODE_SIGNING_REQUIRED=NO \
     CODE_SIGNING_ALLOWED=NO \
     build
   ```
3. To build a Release `.app` and `.dmg`:
   ```bash
   ./build_dmg.sh
   ```

## Design & Code Principles

- **Native macOS first:** Use system SwiftUI/AppKit materials, semantic colors, semantic text styles (`.body`, `.caption`, etc.), and SF Symbols so Light and Dark modes stay native.
- **Zero external dependencies:** Keep the app lightweight and fast to compile with Apple frameworks only.
- **Human-first signal:** Keep automation bots quiet by default and avoid noisy banners or alerts.
- **Accessibility:** Maintain keyboard navigation (`↑/↓`, `Return`, `Space`, `⌘1–3`, `⌘F`, `⌘R`, `⌘,`, `⌘⇧A`, `Esc`), VoiceOver labels/actions, and `accessibilityReduceMotion` support.
- **No secrets in git:** Never commit tokens or private credentials. Optional OAuth Device Flow configuration belongs in `Config/OAuthConfig.xcconfig` locally or via CI build settings.

## Submitting a Pull Request

1. Fork the repository and create a focused branch.
2. Make sure `xcodebuild` succeeds with zero new compiler or asset warnings.
3. Include Light and Dark screenshots for any UI changes.
4. Open a Pull Request using the PR template.
