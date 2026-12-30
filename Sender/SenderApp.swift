import CableCore
import ServiceManagement
import SwiftUI

/// The app with its menu and window. `main.swift` starts it when there is no test flag.
struct SenderApp: App {
    @NSApplicationDelegateAdaptor(SenderDelegate.self) private var delegate

    /// Every flag is for a test, without the menu and the window. The first argument is the name of the program.
    nonisolated static func isTest(_ arguments: [String]) -> Bool {
        arguments.dropFirst().contains { $0.hasPrefix("--") }
    }

    var body: some Scene {
        MenuBarExtra {
            SenderMenu(model: delegate.model, updater: delegate.updater) { delegate.mainWindow.show() }
        } label: {
            SenderIcon(model: delegate.model)
        }
        .menuBarExtraStyle(.menu)
        .commands { AboutCommand(app: "Lendlight") }
    }
}

@MainActor
final class SenderDelegate: NSObject, NSApplicationDelegate {
    let model: SenderModel
    let updater = Updater()
    private(set) lazy var mainWindow = MainWindowController(title: "Lendlight", content: SenderView(model: model, updater: updater))

    private var signals: [DispatchSourceSignal] = []

    override convenience init() {
        do {
            self.init(try .saved())
        } catch {
            log("cannot read this Mac's key: \(error)")
            MissingKeyAlert.show(app: "Lendlight", here: "this Mac", there: "the iMac")
            exit(1)
        }
    }

    private init(_ credentials: Credentials) {
        var options = SenderRun.Options()
        options.sharesInput = SenderSharing.isOn(in: .standard)
        model = SenderModel(SenderRun(options, credentials: credentials, settings: .standard),
                            loginItem: LoginItem(SMAppService.mainApp))
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let isAtLogin = isAtLogin
        // "Reopen windows when logging back in" would open the window at login. Only "Open at login" starts the app.
        NSApp.disableRelaunchOnLogin()
        // `terminate` waits in a run loop of its own, where nothing else on the main queue would run if it came from there.
        signals = onStopSignals { RunLoop.main.perform { NSApp.terminate(nil) } }
        answerSecondCopies { [weak self] in self?.mainWindow.show() }
        mainWindow.onClose = { [model] in model.windowClosed() }
        model.onHidingPicture = { [weak self] in self?.mainWindow.leave($0) }
        model.start()
        updater.isBusy = { [model, mainWindow] in model.overview.isBusyForUpdate || mainWindow.isOpen }
        updater.isWindowOpen = { [mainWindow] in mainWindow.isOpen }
        updater.start()
        if AppStart(isAtLogin: isAtLogin).opensWindow { mainWindow.show() }
    }

    /// macOS says so only in the event that it opens the app with, so ask while the app starts.
    private var isAtLogin: Bool {
        let event = NSAppleEventManager.shared().currentAppleEvent
        return event?.eventID == kAEOpenApplication
            && event?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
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
    let updater: Updater
    let open: () -> Void

    var body: some View {
        ForEach(model.overview.menu, id: \.self) { entry in
            switch entry {
            case .status(let text):
                // Without an action, a line of a menu can't be clicked.
                Text(text)
            case .action(let action, let id):
                Button(action.title) { model.perform(action, on: id) }
            case .control:
                Button("Control iMac") { model.startControl() }
                    .keyboardShortcut("k", modifiers: [.control, .option, .command])
            case .problem(let problem):
                ProblemLine(title: problem.menuTitle, open: open)
            }
        }
        Divider()
        UpdateMenuLine(updater: updater)
        Button("Open Lendlight…", action: open)
        Button("Quit Lendlight") { NSApp.terminate(nil) }
    }
}

private struct SenderIcon: View {
    @ObservedObject var model: SenderModel

    var body: some View {
        MenuBarIcon(isPictureStopped: model.overview.isPictureStopped, description: model.overview.iconDescription)
    }
}
