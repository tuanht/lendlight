// Entry point. So far only the test modes; the app itself comes in a later task.
let arguments = CommandLine.arguments
if arguments.contains("--display-test") {
    runTest(displayTest)
} else if arguments.contains("--mirror-test") {
    runTest(mirrorTest)
} else if let flag = arguments.firstIndex(of: "--capture-test") {
    // An optional size follows, such as 2048x1152.
    let size = arguments.dropFirst(flag + 1).first
    runTest { await captureTest(size: size) }
}
