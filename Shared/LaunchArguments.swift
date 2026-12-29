import Foundation

/// What this process was started with. A build for other people (`scripts/release.sh`) ignores the flags that skip the
/// approval or a click.
let launchArguments: [String] = {
#if DISTRIBUTION
    CommandLine.arguments.filter { !["--loopback", "--untrusted", "--ask"].contains($0) }
#else
    CommandLine.arguments
#endif
}()
