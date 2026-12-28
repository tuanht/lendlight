import CableCore
import ServiceManagement
import SwiftUI

/// The app with its menu and window. `main.swift` starts it when it is no test.
struct ReceiverApp: App {
    @NSApplicationDelegateAdaptor(ReceiverDelegate.self) private var delegate

    /// Whether launchd started this copy, at login or after a crash. The property list of the agent sets the variable.
    static var isAgent: Bool { ProcessInfo.processInfo.environment["LENDLIGHT_AGENT"] != nil }

    var body: some Scene {
        MenuBarExtra {
            ReceiverMenu(model: delegate.model) { delegate.mainWindow.show() }
        } label: {
            ReceiverIcon(model: delegate.model)
        }
        .menuBarExtraStyle(.menu)
    }
}

@MainActor
final class ReceiverDelegate: NSObject, NSApplicationDelegate {
    let model: ReceiverModel
    private(set) lazy var mainWindow = MainWindowController(title: "Lendlight Display", content: ReceiverView(model: model))

    private var signals: [DispatchSourceSignal] = []

    override convenience init() {
        do {
            self.init(try .saved())
        } catch {
            log("cannot read this iMac's key: \(error)")
            exit(1)
        }
    }

    private init(_ credentials: Credentials) {
        model = ReceiverModel(StreamReceiver(credentials: credentials, loopback: false, smallWindow: false),
                              approved: credentials.trusted.all,
                              loginItem: LoginItem(SMAppService.agent(plistName: "dev.lendlight.receiver.agent.plist")))
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // `terminate` waits in a run loop of its own, where nothing else on the main queue would run if it came from there.
        signals = onStopSignals { RunLoop.main.perform { NSApp.terminate(nil) } }
        answerSecondCopies { [weak self] in self?.mainWindow.show() }
        model.start()
        if model.overview.opensWindowAtLaunch { mainWindow.show() }
    }

    /// The app was opened again, in Finder for example.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        mainWindow.show()
        return false
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// Leaving at once would leave the name on the network for a while.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        model.stop()
        // With code 0, so that launchd doesn't open the app again.
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.5) { exit(0) }
        return .terminateLater
    }
}

struct ReceiverMenu: View {
    @ObservedObject var model: ReceiverModel
    let open: () -> Void

    var body: some View {
        ForEach(model.overview.menu, id: \.self) { entry in
            switch entry {
            case .status(let text):
                // Without an action, a line of a menu can't be clicked.
                Text(text)
            case .showDisplay(let title, let id):
                Button(title) { model.showDisplay(id) }
            case .problem(let title):
                ProblemLine(title: title, open: open)
            }
        }
        Divider()
        Button("Open Lendlight Display…", action: open)
        Button("Quit Lendlight Display") { NSApp.terminate(nil) }
    }
}

private struct ReceiverIcon: View {
    @ObservedObject var model: ReceiverModel

    var body: some View {
        MenuBarIcon(isPictureStopped: model.overview.isPictureStopped, description: model.overview.iconDescription)
    }
}
