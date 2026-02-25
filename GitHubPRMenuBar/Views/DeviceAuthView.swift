import SwiftUI

struct DeviceAuthView: View {
    @Environment(\.dismiss) var dismiss
    @State private var userCode: String = ""
    @State private var verificationUri: String = ""
    @State private var expiresIn: Int = 900
    @State private var isPolling: Bool = false
    @State private var errorMessage: String?
    @State private var timeRemaining: Int = 900
    @State private var timer: Timer?

    var onSuccess: () -> Void

    var body: some View {
        VStack(spacing: 20) {
            Image(systemName: "shield.checkmark.fill")
                .font(.system(size: 50))
                .foregroundColor(.blue)

            Text("Device Authentication")
                .font(.title)
                .bold()

            Text("Enter the code below on GitHub to authorize")
                .font(.subheadline)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)

            // User Code Display
            if !userCode.isEmpty {
                VStack(spacing: 12) {
                    Text("Your Code:")
                        .font(.caption)
                        .foregroundColor(.secondary)

                    Text(userCode)
                        .font(.system(size: 32, weight: .bold, design: .monospaced))
                        .foregroundColor(.primary)
                        .padding()
                        .background(Color.gray.opacity(0.1))
                        .cornerRadius(8)

                    HStack(spacing: 12) {
                        Button("Copy Code") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(userCode, forType: .string)
                        }
                        .buttonStyle(.bordered)

                        Button("Open GitHub") {
                            if let url = URL(string: verificationUri) {
                                NSWorkspace.shared.open(url)
                            }
                        }
                        .buttonStyle(.borderedProminent)
                    }

                    // Countdown timer
                    HStack {
                        Image(systemName: "clock")
                        Text("Expires in \(formatTime(timeRemaining))")
                    }
                    .font(.caption)
                    .foregroundColor(timeRemaining < 120 ? .red : .secondary)
                }
            }

            if isPolling {
                ProgressView("Waiting for authorization...")
                    .padding()
            }

            if let error = errorMessage {
                Text(error)
                    .font(.caption)
                    .foregroundColor(.red)
                    .multilineTextAlignment(.center)
            }

            HStack(spacing: 12) {
                Button("Cancel") {
                    cleanup()
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
            }
        }
        .padding(30)
        .frame(width: 500)
        .onAppear {
            startDeviceFlow()
        }
        .onDisappear {
            cleanup()
        }
    }

    private func startDeviceFlow() {
        Task {
            do {
                // Request device codes
                print("🔐 Requesting device codes...")
                let response = try await GitHubOAuthManager.shared.startDeviceFlow()
                print("✅ Device codes received: \(response.userCode)")

                await MainActor.run {
                    userCode = response.userCode
                    verificationUri = response.verificationUri
                    expiresIn = response.expiresIn
                    timeRemaining = response.expiresIn
                    isPolling = true
                    errorMessage = nil  // Clear any previous errors
                    startTimer()
                }

                // Start polling
                print("🔄 Starting to poll for authorization...")
                let accessToken = try await GitHubOAuthManager.shared.startPolling(timeout: TimeInterval(response.expiresIn))
                print("✅ Access token received!")

                // Save token and complete setup
                await MainActor.run {
                    print("💾 Saving token...")
                    _ = TokenManager.shared.saveToken(accessToken)
                    UserDefaults.standard.set("device", forKey: "authType")

                    let provider = PATAuthProvider()
                    GitHubAPIClient.shared.switchAuthProvider(provider)

                    print("✅ Authentication complete!")
                    cleanup()
                    dismiss()

                    // Call onSuccess after dismiss to avoid UI issues
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                        onSuccess()
                    }
                }
            } catch DeviceFlowError.deviceFlowDisabled {
                await MainActor.run {
                    isPolling = false
                    errorMessage = "Device flow is not enabled for this GitHub App.\nPlease enable it at github.com/settings/apps"
                    print("❌ Device flow not enabled in GitHub App settings")
                }
            } catch DeviceFlowError.expiredToken {
                await MainActor.run {
                    isPolling = false
                    errorMessage = "Code expired. Please close and try again."
                    print("❌ Device code expired")
                }
            } catch DeviceFlowError.accessDenied {
                await MainActor.run {
                    isPolling = false
                    errorMessage = "Authorization was denied. Please close and try again."
                    print("❌ User denied authorization")
                }
            } catch DeviceFlowError.tokenExchangeFailed {
                await MainActor.run {
                    isPolling = false
                    errorMessage = "Failed to get device code. Check your internet connection."
                    print("❌ Device flow failed")
                }
            } catch {
                await MainActor.run {
                    isPolling = false
                    errorMessage = "Error: \(error.localizedDescription)"
                    print("❌ Device flow error: \(error)")
                }
            }
        }
    }

    private func startTimer() {
        timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { _ in
            timeRemaining -= 1
            if timeRemaining <= 0 {
                cleanup()
                errorMessage = "Code expired. Please try again."
            }
        }
        // Add to run loop to ensure it fires even during UI interactions
        if let timer = timer {
            RunLoop.main.add(timer, forMode: .common)
        }
    }

    private func cleanup() {
        timer?.invalidate()
        timer = nil
        GitHubOAuthManager.shared.cancelDeviceFlow()
    }

    private func formatTime(_ seconds: Int) -> String {
        let minutes = seconds / 60
        let secs = seconds % 60
        return String(format: "%d:%02d", minutes, secs)
    }
}
