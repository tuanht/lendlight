/// For what the user types. Without this, Swift puts every value into a text, also when only something around it is logged.
protocol WithoutContent: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    /// All that a text shows.
    var kind: String { get }
}

extension WithoutContent {
    public var description: String { kind }
    public var debugDescription: String { kind }
    /// `dump` reads this one.
    public var customMirror: Mirror { Mirror(self, children: []) }
}
