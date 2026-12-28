// Entry point. So far only the test modes; the app itself comes in a later task.
if CommandLine.arguments.contains("--display-test") {
    runTest(displayTest)
} else if CommandLine.arguments.contains("--capture-test") {
    runTest(captureTest)
}
