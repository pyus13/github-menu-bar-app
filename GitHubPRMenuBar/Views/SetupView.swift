import SwiftUI

struct SetupView: View {
    @State private var showDeviceAuth: Bool = false
    @Environment(\.dismiss) var dismiss

    var onSetupComplete: () -> Void

    var body: some View {
        VStack(spacing: 20) {
            Image(systemName: "key.fill")
                .font(.system(size: 50))
                .foregroundColor(.blue)

            Text("Welcome to GitHub PR Menu Bar")
                .font(.title)
                .bold()

            Text("Sign in with GitHub Device Flow to get started")
                .font(.subheadline)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 40)

            Button(action: {
                showDeviceAuth = true
            }) {
                HStack {
                    Image(systemName: "qrcode")
                    Text("Sign in with GitHub")
                }
                .frame(width: 300, height: 44)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .sheet(isPresented: $showDeviceAuth) {
                DeviceAuthView {
                    onSetupComplete()
                }
            }

            Text("You'll receive a code to enter on GitHub")
                .font(.caption)
                .foregroundColor(.secondary)

            Button("Cancel") {
                NSApplication.shared.terminate(nil)
            }
            .buttonStyle(.borderless)
            .foregroundColor(.secondary)
        }
        .padding(40)
        .frame(width: 450)
    }
}
