import CableCore
import SwiftUI

/// The content of the main window.
struct ReceiverView: View {
    private static let unlockedTitle = "Keep this iMac unlocked while a Mac is connected"
    private static let unlockedLine = "Anyone here can then use it, also while the Mac is locked."

    @ObservedObject var model: ReceiverModel
    let updater: Updater

    var body: some View {
        Form {
            if !model.notes.isEmpty {
                Section { ForEach(model.notes, id: \.text) { NoteRow(note: $0) } }
            }
            if model.macs.isEmpty {
                Section { Text(model.overview.emptyText) }
            }
            ForEach(model.macs) { link in
                Section {
                    MacRows(link: link) { model.perform($0, on: link.id) } allowControl: { model.allowControl(link.id, $0) }
                        forget: { model.forget(link.id) }
                }
            }
            Section {
                LoginRow(isOn: Binding { model.opensAtLogin } set: { model.openAtLogin($0) }, needsApproval: model.loginNeedsApproval)
                unlockedRow
                if model.overview.showsAccessibility { accessibilityRow }
            }
            UpdateRows(updater: updater)
        }
        .formStyle(.grouped)
        .onChange(of: model.overview) { [before = model.overview] now in
            now.announcements(since: before).forEach(announce)
        }
        .task {
            while !Task.isCancelled {
                model.refresh()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private var unlockedRow: some View {
        VStack(alignment: .leading) {
            Toggle(Self.unlockedTitle, isOn: Binding { model.keepsUnlocked } set: { model.keepUnlocked($0) })
                .accessibilityLabel("\(Self.unlockedTitle). \(Self.unlockedLine)")
            DetailText(Self.unlockedLine).accessibilityHidden(true)
        }
    }

    private var accessibilityRow: some View {
        HStack {
            VStack(alignment: .leading) {
                Text("Accessibility")
                DetailText("Lets an allowed Mac type and click here.")
            }
            .accessibilityElement(children: .combine)
            Spacer()
            if model.overview.isAccessibilityAllowed {
                Text("Allowed").foregroundStyle(.secondary)
            } else {
                Button("Allow…") { model.allowAccessibility() }.accessibilityLabel("Allow Accessibility…")
            }
        }
    }

    /// For VoiceOver.
    private func announce(_ text: String) {
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
    }
}

/// An approved Mac.
struct MacRows: View {
    private static let controlTitle = "Allow it to control this iMac", controlLine = "With its keyboard and trackpad."

    let link: MacLink
    let perform: (MacLink.Action) -> Void
    let allowControl: (Bool) -> Void
    let forget: () -> Void

    private var name: String { PeerName.shown(link.name) }

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading) {
                Text(name)
                DetailText(link.detail)
            }
            .accessibilityElement(children: .combine)
            Spacer()
            if let action = link.action { Button(action.title) { perform(action) } }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(name)
        if let mayControl = link.mayControl {
            VStack(alignment: .leading) {
                Toggle(Self.controlTitle, isOn: Binding { mayControl } set: { allowControl($0) })
                    .accessibilityLabel("\(Self.controlTitle). \(Self.controlLine)")
                DetailText(Self.controlLine).accessibilityHidden(true)
            }
        }
        HStack {
            Spacer()
            ForgetButton(name: name, consequence: "It has to ask again before it can use this iMac.", forget: forget)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(name)
    }
}

/// Something that the user should know.
private struct NoteRow: View {
    let note: IMacNote

    var body: some View {
        HStack {
            DetailText(note.text, isProblem: true)
            Spacer()
            if let button = note.button { Button(button, action: open) }
        }
    }

    private func open() {
        switch note {
        case .localNetwork: SettingsPage.localNetwork.open()
        case .displaySize, .automaticBrightness: SettingsPage.displays.open()
        case .noPicture: break
        }
    }
}
