import CableCore
import ServiceManagement
import SwiftUI

/// The app with its menu and window. `main.swift` starts it when there is no test flag.
struct SenderApp: App {
    @NSApplicationDelegateAdaptor(SenderDelegate.self) private var delegate

    var body: some Scene {
        MenuBarExtra {
            SenderMenu(model: delegate.model) { delegate.mainWindow.show() }
        } label: {
            SenderIcon(model: delegate.model)
        }
        .menuBarExtraStyle(.menu)
    }
}

@MainActor
final class SenderDelegate: NSObject, NSApplicationDelegate {
    let model: SenderModel
    private(set) lazy var mainWindow = MainWindowController(title: "Lendlight", content: SenderView(model: model))

    private let hasApproval: Bool
    private var signals: [DispatchSourceSignal] = []

    override convenience init() {
        do {
            self.init(try .saved())
        } catch {
            log("cannot read this Mac's key: \(error)")
            exit(1)
        }
    }

    private init(_ credentials: Credentials) {
        hasApproval = !credentials.trusted.all.isEmpty
        model = SenderModel(SenderRun(SenderRun.Options(), credentials: credentials, settings: .standard),
                            loginItem: LoginItem(SMAppService.mainApp))
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // `terminate` waits in a run loop of its own, where nothing else on the main queue would run if it came from there.
        signals = onStopSignals { RunLoop.main.perform { NSApp.terminate(nil) } }
        answerSecondCopies { [weak self] in self?.mainWindow.show() }
        model.start()
        if !hasApproval { mainWindow.show() }
    }

    /// The app was opened again, in Finder for example.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        mainWindow.show()
        return false
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// macOS moves the windows of the virtual display best while the app still runs.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        model.stop { DispatchQueue.main.async { NSApp.reply(toApplicationShouldTerminate: true) } }
        // Without the app, the virtual display goes away as well.
        DispatchQueue.global().asyncAfter(deadline: .now() + 2) { exit(0) }
        return .terminateLater
    }
}

struct SenderMenu: View {
    @ObservedObject var model: SenderModel
    let open: () -> Void

    var body: some View {
        ForEach(model.overview.menu, id: \.self) { entry in
            switch entry {
            case .status(let text):
                // Without an action, a line of a menu can't be clicked.
                Text(text)
            case .action(let action, let id):
                Button(action.title) { model.perform(action, on: id) }
            case .problem(let problem):
                Button(action: open) {
                    Label { Text(problem.menuTitle) } icon: { Image(nsImage: .problem) }
                }
                .labelStyle(.titleAndIcon)
            }
        }
        Divider()
        Button("Open Lendlight…", action: open)
        Button("Quit Lendlight") { NSApp.terminate(nil) }
    }
}

private struct SenderIcon: View {
    @ObservedObject var model: SenderModel

    var body: some View {
        // The menu bar ignores `accessibilityLabel`, and takes only the description of the image.
        Image(nsImage: NSImage(systemSymbolName: model.overview.isPictureStopped ? "display.trianglebadge.exclamationmark" : "display",
                               accessibilityDescription: model.overview.iconDescription) ?? NSImage())
    }
}

private extension NSImage {
    /// Menus take the color only from the image itself.
    static let problem: NSImage = {
        let image = NSImage(systemSymbolName: "exclamationmark.triangle.fill", accessibilityDescription: nil)?
            .withSymbolConfiguration(.preferringMulticolor()) ?? NSImage()
        image.isTemplate = false
        return image
    }()
}
