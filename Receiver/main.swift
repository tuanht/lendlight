import AppKit
import CableCore

// With standard output in a file, lines would otherwise appear only at the end.
setvbuf(stdout, nil, _IOLBF, 0)

let arguments = CommandLine.arguments
if !arguments.contains("--loopback"), !arguments.contains("--window") {
    // launchd also starts a copy at once when "Open at login" is turned on, and no window may open then.
    yieldToFirstCopy(quietly: ReceiverApp.isAgent)
    ReceiverApp.main()
}

// With one of these flags, it is a test, without the menu and the window.
let app = NSApplication.shared
app.setActivationPolicy(.accessory)

// Without `--loopback`, only a Mac that the user allowed gets in.
let loopback = arguments.contains("--loopback")
let credentials: Credentials
do {
    credentials = loopback
        ? try .loopback(.receiver, isTrusted: !arguments.contains("--untrusted"))
        : try .saved()
} catch {
    log("cannot read this iMac's key: \(error)")
    exit(1)
}
let receiver = StreamReceiver(credentials: credentials, loopback: loopback, smallWindow: arguments.contains("--window"))
receiver.start()

let stopSignals = onStopSignals {
    log("stopped")
    receiver.stop()
    // Leaving at once would leave the name on the network for a while.
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { exit(0) }
}
app.run()
