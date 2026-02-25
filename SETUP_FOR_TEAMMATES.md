# GitHub PR Menu Bar - Setup Instructions

## Quick Setup (5 minutes)

### Step 1: Install the App
1. Download `GitHubPRMenuBar-v1.0.0.dmg`
2. Open the DMG file
3. Drag `GitHubPRMenuBar.app` to your Applications folder
4. Right-click the app and select "Open" (required for first launch on macOS)

### Step 2: Sign In

**Recommended: OAuth (Easiest)**
1. Launch the app from your Applications folder
2. On the welcome screen, click **"Sign in with GitHub"**
3. Your browser will open to GitHub's authorization page
4. Click "Authorize" to grant access
5. You'll be redirected back to the app automatically
6. Done! The app will start showing your PRs in the menu bar

**Alternative: Personal Access Token**
If you prefer not to use OAuth or need offline access:
1. Go to https://github.com/settings/tokens/new
2. Give it a name like "PR Menu Bar"
3. Set expiration to "No expiration" (or your preferred duration)
4. Select these scopes:
   - ✅ **repo** (Full control of private repositories)
   - ✅ **read:user** (Read user profile data)
5. Click "Generate token" at the bottom
6. **Copy the token immediately** (you won't be able to see it again!)
7. Launch the app and paste your token in the setup screen
8. Click "Continue"

## Features

- 📋 See all PRs you're involved in (authored, reviewing, or mentioned)
- ✅ Check status indicators (green ✓, red ✗, orange ⏱)
- ⏰ Days open counter for each PR
- 🚨 "OVERDUE" badge for PRs exceeding review threshold
- 🔄 Auto-refresh every 5 minutes (configurable)

## Settings

Click the PR menu bar icon → Settings to customize:

- **Auto-refresh interval**: How often to fetch new PRs (5-60 minutes)
- **Overdue threshold**: Mark PRs as overdue after X days (default: 3)
- **PR limits**: Reduce API usage by limiting how many PRs to fetch
  - Max open PRs: 30 (default)
  - Max merged PRs: 20 (default)
- **Repository filter**: (Optional) Select specific repositories to monitor
  - Click "Fetch Repos" to load your repositories
  - Use search box to find repositories quickly
  - Check the repositories you want to monitor
  - Leave all unchecked to monitor all repositories

## Troubleshooting

### OAuth Authentication Issues

#### Browser doesn't open when clicking "Sign in with GitHub"
- Make sure you have a default browser set
- Try clicking the button again
- If still not working, use the Personal Access Token option instead

#### After authorizing in browser, nothing happens
- Make sure the app is still running
- Check if a new window opened in the app
- Try closing and reopening the app, then try OAuth again
- If still not working, use the Personal Access Token option

#### "OAuth callback failed" error
- Make sure you authorized the correct GitHub App
- Try signing out in Settings and signing in again
- Clear your browser cookies for github.com and try again

### Personal Access Token Issues

#### "Invalid token" error
- Make sure you selected both `repo` and `read:user` scopes
- Make sure you copied the entire token (starts with `ghp_`)
- Try generating a new token

### General Issues

#### "Rate limit exceeded"
- Click "Rate Limit" button to check your usage
- You have 5,000 API calls per hour
- Increase "Auto-refresh interval" to 10-15 minutes
- Reduce "Max open PRs" and "Max merged PRs" in Settings
- Use repository filtering to monitor only specific repos

#### App doesn't show my PRs
- Make sure your authentication is valid (check Settings)
- Try clicking the refresh button (↻) in the app
- Check if you have repository filter enabled (Settings → Repository Filter)

## Need Help?

Contact your team admin or check the GitHub repository for issues.

## Security Note

Your Personal Access Token is stored securely in your macOS Keychain and never leaves your computer.
