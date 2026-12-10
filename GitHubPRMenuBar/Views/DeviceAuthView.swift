import SwiftUI
import AppKit

struct DeviceAuthView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var userCode: String = ""
    @State private var verificationUri: String = ""
    @State private var isPolling: Bool = false
    @State private var isSuccess: Bool = false
    @State private var errorMessage: String?
    @State private var timeRemaining: Int = 900
    @State private var countdownTimer: Timer?
    @State private var copiedFeedback: Bool = false

    var onSuccess: (GitHubUser?) -> Void

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: isSuccess ? "checkmark.circle.fill" : "person.badge.key.fill")
                .font(.largeTitle)
                .foregroundColor(isSuccess ? .green : .accentColor)

            Text(isSuccess ? "Signed in to GitHub" : "Sign in with GitHub")
                .font(.title2)
                .fontWeight(.semibold)

            if !isSuccess {
                Text("Enter this code in your browser to authorize GitHub PR Menu Bar.")
                    .font(.callout)
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
            }

            if !userCode.isEmpty && !isSuccess {
                VStack(spacing: 12) {
                    Text(userCode)
                        .font(.title.monospaced().weight(.bold))
                        .padding(.horizontal, 20)
                        .padding(.vertical, 12)
                        .background(Color.primary.opacity(0.06))
                        .cornerRadius(8)
                        .textSelection(.enabled)

                    Button {
                        copyAndOpenGitHub()
                    } label: {
                        Label(
                            copiedFeedback ? "Code copied — opening GitHub…" : "Copy code & open GitHub",
                            systemImage: "doc.on.doc"
                        )
                        .frame(minWidth: 220)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)

                    HStack(spacing: 4) {
                        Image(systemName: "clock")
                            .font(.caption)
                        Text("Expires in \(formatTime(timeRemaining))")
                            .font(.caption)
                            .monospacedDigit()
                    }
                    .foregroundColor(timeRemaining < 120 ? .orange : .secondary)
                }
            }

            if isPolling && !isSuccess {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text("Waiting for you to approve in the browser…")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }

            if let errorMessage {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundColor(.red)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 12) {
                Button(isSuccess ? "Continue" : "Cancel") {
                    cleanup()
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                if errorMessage != nil && GitHubOAuthManager.shared.isDeviceFlowConfigured {
                    Button("Try Again") {
                        startDeviceFlow()
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
        }
        .padding(24)
        .frame(width: 420)
        .onAppear {
            startDeviceFlow()
        }
        .onDisappear {
            cleanup()
        }
    }

    private func copyAndOpenGitHub() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(userCode, forType: .string)
        copiedFeedback = true
        if let url = URL(string: verificationUri) {
            NSWorkspace.shared.open(url)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
            copiedFeedback = false
        }
    }

    private func startDeviceFlow() {
        errorMessage = nil
        isPolling = true

        Task {
            do {
                let response = try await GitHubOAuthManager.shared.startDeviceFlow()
                await MainActor.run {
                    userCode = response.userCode
                    verificationUri = response.verificationUri
                    timeRemaining = response.expiresIn
                    startCountdown()
                }

                let token = try await GitHubOAuthManager.shared.startPolling(timeout: TimeInterval(response.expiresIn))
                TokenManager.shared.saveToken(token)
                AppSettings.shared.authMethod = .deviceFlow
                GitHubAPIClient.shared.clearCache()
                let user = await GitHubAPIClient.shared.validateToken()

                await MainActor.run {
                    isPolling = false
                    isSuccess = true
                    stopCountdown()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                        dismiss()
                        onSuccess(user)
                    }
                }
            } catch is CancellationError {
                // Dismissed by user
            } catch {
                await MainActor.run {
                    isPolling = false
                    stopCountdown()
                    errorMessage = error.localizedDescription
                }
            }
        }
    }

    private func startCountdown() {
        stopCountdown()
        countdownTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { _ in
            if timeRemaining > 0 {
                timeRemaining -= 1
            } else {
                cleanup()
                errorMessage = "The code expired. Click Try Again for a new code."
            }
        }
    }

    private func stopCountdown() {
        countdownTimer?.invalidate()
        countdownTimer = nil
    }

    private func cleanup() {
        stopCountdown()
        GitHubOAuthManager.shared.cancelDeviceFlow()
    }

    private func formatTime(_ seconds: Int) -> String {
        String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}
