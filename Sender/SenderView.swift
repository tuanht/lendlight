import CableCore
import SwiftUI

/// The content of the main window.
struct SenderView: View {
    @ObservedObject var model: SenderModel

    var body: some View {
        Form {
            if model.iMacs.isEmpty {
                Section { SearchRow(status: model.overview.searchStatus) { model.perform($0, on: "") } }
            }
            ForEach(model.iMacs) { link in
                Section { IMacRow(link: link) { model.perform($0, on: link.id) } forget: { model.forget(link.id) } }
            }
            Section { loginRow }
            Section("Permissions") { screenRecordingRow }
        }
        .formStyle(.grouped)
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

    private var loginRow: some View {
        VStack(alignment: .leading) {
            Toggle("Open at login", isOn: Binding { model.opensAtLogin } set: { model.openAtLogin($0) })
                .accessibilityLabel(model.loginNeedsApproval ? "Open at login. \(Self.loginProblem)" : "Open at login")
            if model.loginNeedsApproval {
                HStack {
                    DetailText(Self.loginProblem, isProblem: true).accessibilityHidden(true)
                    Spacer()
                    Button("Open Settings…") { SettingsPage.loginItems.open() }
                }
            }
        }
    }

    private static let loginProblem = "Allow it under Login Items in System Settings."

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

/// An iMac that is approved or found.
struct IMacRow: View {
    let link: IMacLink
    let perform: (LinkAction) -> Void
    let forget: () -> Void

    @State private var isAsking = false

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
                if link.isApproved { Button("Forget…") { isAsking = true } }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(name)
        .confirmationDialog("Forget “\(name)”?", isPresented: $isAsking) {
            Button("Forget", role: .destructive, action: forget)
            Button("Cancel", role: .cancel) {}.keyboardShortcut(.defaultAction)
        } message: {
            Text("Lendlight disconnects and won't connect by itself again. Your display size for this iMac is forgotten too.")
        }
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

/// The smaller line under a title, with a warning symbol if it is about a problem.
private struct DetailText: View {
    private let text: String
    private let isProblem: Bool

    init(_ text: String, isProblem: Bool = false) {
        self.text = text
        self.isProblem = isProblem
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            if isProblem {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow).accessibilityHidden(true)
            }
            Text(text).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .font(.callout)
    }
}
