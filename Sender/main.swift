import CableCore
import Foundation

let arguments = CommandLine.arguments
if arguments.contains(HangGuard.flag) { HangGuard.run() }
if arguments.contains("--display-test") {
    runTest(displayTest)
} else if arguments.contains("--mirror-test") {
    runTest(mirrorTest)
} else if let flag = arguments.firstIndex(of: "--capture-test") {
    // An optional size follows, such as 2048x1152. Without one, all of them are tested.
    let size = arguments.dropFirst(flag + 1).first
    runTest(within: 120) { await captureTest(size: size) }
} else if arguments.contains("--brightness-test") {
    runTest(within: 75) { await brightnessTest() }
} else if arguments.contains("--input-test") {
    // Words for the kinds can follow, such as `gestures pinch sideways`. Without one, all of them are tested.
    var gestures: [GestureKind]?
    if let first = arguments.firstIndex(of: "gestures") {
        gestures = GestureKind.toTest(Array(arguments[(first + 1)...]))
        if gestures == nil {
            print("after gestures: \(GestureKind.allCases.map(\.word).joined(separator: ", ")), or nothing for all of them")
            exit(2)
        }
    }
    let test = InputTest(gestures: gestures)
    runTest(within: gestures.map(InputTest.longest(forGestures:)) ?? InputTest.longest, cleanUp: { test.giveBack() }) { await test.run() }
}

setvbuf(stdout, nil, _IOLBF, 0)
if !SenderApp.isTest(arguments) {
    yieldToFirstCopy(isTest: SenderApp.isTest)
    SenderApp.main()
}

// With a flag, it is a test, without the menu and the window.
var options = SenderRun.Options()
options.stream.wholeFrames = arguments.contains("--whole-frames")
options.stream.verify = arguments.contains("--verify")
options.pattern = arguments.contains("--pattern")
// For tests on one Mac.
options.loopback = arguments.contains("--loopback")
options.ask = arguments.contains("--ask")
// For measuring.
if let flag = arguments.firstIndex(of: "--in-flight") {
    guard let count = arguments.dropFirst(flag + 1).first.flatMap(Int.init), (1 ... 6).contains(count) else {
        print("--in-flight needs a number from 1 to 6")
        exit(2)
    }
    options.stream.inFlight = count
}
if let flag = arguments.firstIndex(of: "--seconds") {
    guard let seconds = arguments.dropFirst(flag + 1).first.flatMap(Double.init), seconds > 0 else {
        print("--seconds needs a number")
        exit(2)
    }
    options.seconds = seconds
}
let credentials: Credentials
do {
    // Without `--loopback`, only an iMac whose user allowed this Mac gets the picture.
    credentials = options.loopback
        ? try .loopback(.sender, isTrusted: !arguments.contains("--untrusted"))
        : try .saved()
} catch {
    log("cannot read this Mac's key: \(error)")
    exit(1)
}
runSender(options, credentials: credentials)
