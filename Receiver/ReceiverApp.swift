import CableCore
import ServiceManagement
import SwiftUI

/// The app with its menu and window. `main.swift` starts it when it is no test.
struct ReceiverApp: App {
    @NSApplicationDelegateAdaptor(ReceiverDelegate.self) private var delegate

    /// These flags are for tests, without the menu and the window.
    nonisolated static func isTest(_ arguments: [String]) -> Bool {
        ["--loopback", "--window", "--brightness-test", "--input-test"].contains { arguments.contains($0) }
    }

    var body: some Scene {
        MenuBarExtra {
            ReceiverMenu(model: delegate.model, updater: delegate.updater) { delegate.mainWindow.show() }
        } label: {
            ReceiverIcon(model: delegate.model)
        }
        .menuBarExtraStyle(.menu)
        .commands { AboutCommand(app: "Lendlight Display") }
    }
}

@MainActor
final class ReceiverDelegate: NSObject, NSApplicationDelegate {
    let model: ReceiverModel
    let updater = Updater()
    private(set) lazy var mainWindow = MainWindowController(title: "Lendlight Display",
                                                            content: ReceiverView(model: model, updater: updater))

    private lazy var keeper = MainWindowKeeper(mainWindow)
    private var signals: [DispatchSourceSignal] = []

    override convenience init() {
        do {
            self.init(try .saved())
        } catch {
            log("cannot read this iMac's key: \(error)")
            MissingKeyAlert.show(app: "Lendlight Display", here: "this iMac", there: "your Mac")
            // After any other code, launchd would start the app again and again.
            exit(HandOver.isNeeded ? 0 : 1)
        }
    }

    private init(_ credentials: Credentials) {
        let failsSwitch = CommandLine.arguments.contains("--fail-automatic-switch")
        model = ReceiverModel(StreamReceiver(credentials: credentials, loopback: false, smallWindow: false,
                                             brightness: failsSwitch ? .failingSwitch : .normal, input: .normal),
                              approved: credentials.trusted.all,
                              loginItem: LoginItem(SMAppService.agent(plistName: "\(Bundle.main.bundleIdentifier ?? "").agent.plist"), build: buildHash))
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // "Reopen windows when logging back in" would open the window at login. Only "Open at login" starts the app.
        NSApp.disableRelaunchOnLogin()
        PictureStage.shared.onEnd = { [keeper] in keeper.pictureEnded() }
        // `terminate` waits in a run loop of its own, where nothing else on the main queue would run if it came from there.
        signals = onStopSignals { RunLoop.main.perform { NSApp.terminate(nil) } }
        answerSecondCopies { [weak self] in self?.mainWindow.show() }
        if HandOver.isNeeded {
            model.handOver = { [weak self] in HandOver.start(opensWindow: self?.keeper.isMainWindowOpen == true, isReady: $0) }
        }
        model.installUpdate = { [updater] in updater.isWaiting ? { updater.installNow() } : nil }
        model.start()
        updater.isBusy = { [model, keeper] in
            model.overview.isBusyForUpdate(keepsUnlocked: model.keepsUnlocked) || PictureStage.shared.isInUse
                || PictureStage.shared.isAsking || keeper.isMainWindowOpen
        }
        updater.isWindowOpen = { [keeper] in keeper.isMainWindowOpen }
        updater.start()
        // launchd opens it at login and after a crash.
        if AppStart(isAtLogin: HandOver.isNeeded, windowBeforeHandOver: HandOver.windowBefore).opensWindow { mainWindow.show() }
    }

    /// The app was opened again, in Finder or with its Dock icon, which also shows for the picture.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !PictureStage.shared.comeBack() { mainWindow.show() }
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
    let updater: Updater
    let open: () -> Void

    var body: some View {
        ForEach(model.overview.menu, id: \.self) { entry in
            switch entry {
            case .status(let text):
                // Without an action, a line of a menu can't be clicked.
                Text(text)
            case .showDisplay(let title, let id):
                Button(title) { model.showDisplay(id) }
            case .stopControl(let title, let id):
                Button(title) { model.allowControl(id, false) }
            case .problem(let title):
                ProblemLine(title: title, open: open)
            }
        }
        Divider()
        UpdateMenuLine(updater: updater)
        Button("Open Lendlight Display…", action: open)
        Button("Quit Lendlight Display") { NSApp.terminate(nil) }
    }
}

private struct ReceiverIcon: View {
    @ObservedObject var model: ReceiverModel

    var body: some View {
        MenuBarIcon(isPictureStopped: model.overview.isPictureStopped, isControlled: model.overview.isControlled,
                    description: model.overview.iconDescription)
    }
}
