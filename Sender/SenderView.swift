import CableCore
import SwiftUI

/// The content of the main window.
struct SenderView: View {
    @ObservedObject var model: SenderModel
    let updater: Updater
    @State private var explainsAccessibility = false

    var body: some View {
        Form {
            if model.iMacs.isEmpty {
                Section { SearchRow(status: model.overview.searchStatus) { model.perform($0, on: "") } }
            }
            ForEach(model.iMacs) { link in
                Section {
                    IMacRow(link: link) { model.perform($0, on: link.id) } forget: { model.forget(link.id) }
                    if link.connection == .connected { PerformanceRows(model: model.performance) }
                }
            }
            Section {
                FollowRow(isOn: Binding { model.isFollowing } set: { model.follow($0) }, situation: model.overview.following,
                          resolve: model.resolveFollowing)
                SharingRow(isOn: Binding { model.isSharing } set: { model.share($0) }, situation: model.overview.sharing)
                LoginRow(isOn: Binding { model.opensAtLogin } set: { model.openAtLogin($0) }, needsApproval: model.loginNeedsApproval)
            }
            Section("Permissions") {
                screenRecordingRow
                accessibilityRow
            }
            UpdateRows(updater: updater)
        }
        .formStyle(.grouped)
        .sheet(isPresented: Binding { model.isSetupOpen } set: { if !$0 { model.dismissSetupSheet() } }) {
            BrightnessSetupSheet(sheet: model.setupSheet, toggleSettings: model.toggleIMacSettings, dismiss: model.dismissSetupSheet)
        }
        .sheet(isPresented: $explainsAccessibility) {
            AccessibilitySheet {
                explainsAccessibility = false
                model.allowAccessibility()
            } dismiss: { explainsAccessibility = false }
        }
        .onChange(of: model.overview) { before, now in
            for text in now.announcements(since: before) { AccessibilityNotification.Announcement(text).post() }
        }
        .task {
            while !Task.isCancelled {
                model.refresh()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private var screenRecordingRow: some View {
        HStack {
            VStack(alignment: .leading) {
                Text("Screen Recording")
                DetailText("Shows the picture on the iMac."
                    + (!model.overview.isCaptureAllowed && model.askedForScreenRecording ? " If macOS asks, choose Quit & Reopen." : ""))
            }
            .accessibilityElement(children: .combine)
            Spacer()
            if model.overview.isCaptureAllowed {
                Text("Allowed").foregroundStyle(.secondary)
            } else {
                Button("Allow…") { model.allowScreenRecording() }
                    .accessibilityLabel(MacProblem.screenRecording.menuTitle)
            }
        }
    }
}

// MARK: Accessibility

extension SenderView {
    private var accessibilityRow: some View {
        HStack {
            VStack(alignment: .leading) {
                Text("Accessibility")
                DetailText("For the brightness keys and sharing.")
            }
            .accessibilityElement(children: .combine)
            Spacer()
            if model.isAccessibilityAllowed {
                Text("Allowed").foregroundStyle(.secondary)
            } else {
                Button("Allow…") {
                    if Permission.hasProtectionOverride { explainsAccessibility = true } else { model.allowAccessibility() }
                }
                .accessibilityLabel("Allow Accessibility…")
            }
        }
    }
}

/// An iMac that is approved or found.
struct IMacRow: View {
    let link: IMacLink
    let perform: (LinkAction) -> Void
    let forget: () -> Void

    private var name: String { PeerName.shown(link.name) }

    var body: some View {
        let status = link.status
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading) {
                Text(name)
                DetailText(status.detail, isProblem: status.isProblem)
            }
            .accessibilityElement(children: .combine)
            Spacer()
            VStack(alignment: .trailing) {
                if let action = status.action { Button(action.title) { perform(action) } }
                if link.isApproved {
                    ForgetButton(name: name, consequence: "Lendlight disconnects and won't connect by itself again. "
                        + "Your display size for this iMac is forgotten too.", forget: forget)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(name)
    }
}

/// Stands in for the iMac while there is none.
private struct SearchRow: View {
    let status: LinkStatus
    let perform: (LinkAction) -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading) {
                Text(status.menu)
                DetailText(status.detail, isProblem: status.isProblem)
            }
            .accessibilityElement(children: .combine)
            Spacer()
            if let action = status.action { Button(action.title) { perform(action) } }
        }
    }
}
