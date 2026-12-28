import CableCore
import SwiftUI

/// The content of the main window.
struct ReceiverView: View {
    @ObservedObject var model: ReceiverModel

    var body: some View {
        Form {
            if !model.notes.isEmpty {
                Section { ForEach(model.notes, id: \.text) { NoteRow(note: $0) } }
            }
            if model.macs.isEmpty {
                Section { Text(model.overview.emptyText) }
            }
            ForEach(model.macs) { link in
                Section { MacRows(link: link) { model.perform($0, on: link.id) } forget: { model.forget(link.id) } }
            }
            Section {
                LoginRow(isOn: Binding { model.opensAtLogin } set: { model.openAtLogin($0) }, needsApproval: model.loginNeedsApproval)
            }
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

    /// For VoiceOver.
    private func announce(_ text: String) {
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
    }
}

/// An approved Mac.
private struct MacRows: View {
    let link: MacLink
    let perform: (MacLink.Action) -> Void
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
