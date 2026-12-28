import SwiftUI

/// "Open at login", with a hint while macOS waits for the user's approval.
struct LoginRow: View {
    private static let problem = "Allow it under Login Items in System Settings."

    @Binding var isOn: Bool
    let needsApproval: Bool

    var body: some View {
        VStack(alignment: .leading) {
            Toggle("Open at login", isOn: $isOn)
                .accessibilityLabel(needsApproval ? "Open at login. \(Self.problem)" : "Open at login")
            if needsApproval {
                HStack {
                    DetailText(Self.problem, isProblem: true).accessibilityHidden(true)
                    Spacer()
                    Button("Open Settings…") { SettingsPage.loginItems.open() }
                }
            }
        }
    }
}
