import Foundation

enum AppConfig {
    static let githubClientID: String = Secrets.githubClientID

    enum Keychain {
        static let oauthService             = "com.githubprmenubar.oauth"
        static let tokenService             = "com.githubprmenubar.token"
        static let slackService             = "com.githubprmenubar.slack"

        static let githubTokenAccount       = "github-token"
        static let oauthRefreshTokenAccount = "refresh_token"
        static let slackWebhookAccount      = "slack-webhook-url"
    }
}
