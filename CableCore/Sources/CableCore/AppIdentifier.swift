/// The two bundle IDs of an app. A debug build has its own, so that macOS keeps its permissions, keys and settings apart from
/// the release's. Still only one of the two may run.
public enum AppIdentifier {
    private static let suffix = ".debug"

    /// The one of the release, for what both builds share.
    public static func release(_ identifier: String) -> String {
        identifier.hasSuffix(suffix) ? String(identifier.dropLast(suffix.count)) : identifier
    }

    public static func both(_ identifier: String) -> [String] { [release(identifier), release(identifier) + suffix] }
}
