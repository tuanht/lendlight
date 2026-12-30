import CableCore
import SwiftUI

/// The last section of the main window: the version, and how it gets a new one.
struct UpdateRows: View {
    @ObservedObject var updater: Updater

    var body: some View {
        Section {
            if Updater.isAvailable {
                // Sparkle can't do anything for a copy that it can't replace.
                if updater.policy.state != .cannotReplace { Toggle("Update automatically", isOn: $updater.isAutomatic) }
                HStack {
                    Text(updater.policy.line(version: updater.version)).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    button
                }
            } else {
                Text("Version \(updater.version)")
            }
        }
    }

    @ViewBuilder private var button: some View {
        switch updater.policy.state {
        case .idle, .failed: Button("Check for Updates…") { updater.check() }
        case .waiting: Button("Update Now") { updater.installNow() }
        case .cannotReplace: Button("Download…") { updater.openRelease() }
        }
    }
}

/// Offers an update in the menu once it has found no quiet moment for long.
struct UpdateMenuLine: View {
    @ObservedObject var updater: Updater

    var body: some View {
        if let title = updater.menuTitle { Button(title) { updater.installNow() } }
    }
}
