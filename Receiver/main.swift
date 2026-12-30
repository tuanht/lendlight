import AppKit
import CableCore

// With standard output in a file, lines would otherwise appear only at the end.
setvbuf(stdout, nil, _IOLBF, 0)

let arguments = launchArguments
if !ReceiverApp.isTest(arguments) {
    HandOver.waitForOldCopy()
    if HandOver.isNeeded { LoginItem.wasStartedByLaunchd(build: buildHash) }
    // launchd also starts a copy at once when "Open at login" is turned on, and no window may open then.
    yieldToFirstCopy(isTest: ReceiverApp.isTest, quietly: HandOver.isNeeded)
    ReceiverApp.main()
}

if arguments.contains("--brightness-test") {
    var seconds = 30.0
    if let flag = arguments.firstIndex(of: "--seconds") {
        guard let given = arguments.dropFirst(flag + 1).first.flatMap(Double.init), given > 0, given.isFinite else {
            print("--seconds needs a number")
            exit(2)
        }
        seconds = given
    }
    runBrightnessTest(watching: seconds)
}

if arguments.contains("--input-test") { runInputTest(gestures: arguments.contains("gestures")) }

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
// Full screen covers the whole screen of the only Mac then, so it has to be asked for.
let receiver = StreamReceiver(credentials: credentials, loopback: loopback,
                              smallWindow: !loopback || !arguments.contains("--full-screen"))
receiver.start()

let stopSignals = onStopSignals {
    log("stopped")
    receiver.stop()
    // Leaving at once would leave the name on the network for a while.
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { exit(0) }
}
app.run()
