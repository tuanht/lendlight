import CableCore
import SwiftUI

/// The switch for following this Mac's brightness, with what stands in its way.
struct FollowRow: View {
    private static let title = "Follow the MacBook's brightness"

    @Binding var isOn: Bool
    let situation: FollowSituation
    let resolve: () -> Void

    var body: some View {
        VStack(alignment: .leading) {
            Toggle(Self.title, isOn: situation.isEnabled ? $isOn : .constant(false))
                .disabled(!situation.isEnabled)
                .accessibilityLabel(situation.line.map { "\(Self.title). \($0)" } ?? Self.title)
            if let line = situation.line {
                HStack {
                    DetailText(line, isProblem: situation.isProblem).accessibilityHidden(true)
                    Spacer()
                    if let button = situation.button { Button(button, action: resolve) }
                }
            }
        }
    }
}

/// How to turn off the iMac's automatic brightness by hand.
struct BrightnessSetupSheet: View {
    let sheet: BrightnessSetup.Sheet
    let toggleSettings: () -> Void
    let dismiss: () -> Void

    var body: some View {
        SheetLayout(title: "Turn off automatic brightness on the iMac") {
            Text((sheet.isUnreadable ? "Lendlight can't check this setting." : "Lendlight couldn't turn it off by itself.")
                + " Otherwise both Macs would try to set the iMac's brightness.")
            Text("1. Click the button below. The picture hides, and Display settings open on the iMac.")
            Text("2. With the iMac's own mouse, turn off “Automatically adjust brightness”.")
        } buttons: {
            Button(sheet.isUnreadable ? "Done" : "Not Now", action: dismiss).keyboardShortcut(.cancelAction)
            Button(sheet.isShowingSettings ? "Show the picture again" : "Show the iMac's display settings", action: toggleSettings)
                .keyboardShortcut(.defaultAction)
        }
    }
}

/// From macOS 27.3 on, the Accessibility permission has another name and a strong warning.
struct AccessibilitySheet: View {
    static var isNeeded: Bool {
        ProcessInfo.processInfo.isOperatingSystemAtLeast(.init(majorVersion: 27, minorVersion: 3, patchVersion: 0))
    }

    let openSettings: () -> Void
    let dismiss: () -> Void

    var body: some View {
        SheetLayout(title: "Allow Accessibility") {
            Text("macOS now lists this under System & App Protection Override. Choose Lendlight there, then **Bypass System Protections**.")
            Text("macOS shows a strong warning, because this lets an app see and change what you type and click. "
                + "Lendlight uses it only for the brightness keys and for controlling the iMac.")
        } buttons: {
            Button("Not Now", action: dismiss).keyboardShortcut(.cancelAction)
            Button("Open Settings", action: openSettings).keyboardShortcut(.defaultAction)
        }
    }
}

private struct SheetLayout<Content: View, Buttons: View>: View {
    let title: String
    @ViewBuilder let content: Content
    @ViewBuilder let buttons: Buttons

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.headline).accessibilityAddTraits(.isHeader)
            content.fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                buttons
            }
            .padding(.top, 8)
        }
        .padding(20)
        .frame(width: 400)
    }
}
