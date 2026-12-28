import AppKit
import CableCore

// With standard output in a file, lines would otherwise appear only at the end.
setvbuf(stdout, nil, _IOLBF, 0)

let arguments = CommandLine.arguments
let app = NSApplication.shared
app.setActivationPolicy(.accessory)

// Both are for tests on one Mac.
let receiver = StreamReceiver(loopback: arguments.contains("--loopback"), smallWindow: arguments.contains("--window"))
receiver.start()

let stopSignals = onStopSignals {
    log("stopped")
    receiver.stop()
    // Leaving at once would leave the name on the network for a while.
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { exit(0) }
}
app.run()
