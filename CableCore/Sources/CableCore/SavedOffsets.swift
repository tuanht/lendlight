import Foundation

/// How much brighter than each sender the user wants the iMac, by the sender's public key.
public struct SavedOffsets: Sendable {
    /// For `UserDefaults`: the offset under the key in Base64.
    public private(set) var stored: [String: Double]

    /// `stored` is what `UserDefaults` returned. Anything unreadable in it is left out.
    public init(stored: Any?) {
        self.stored = (stored as? [String: Any] ?? [:]).compactMapValues { value in
            guard let offset = value as? Double, (-1 ... 1).contains(offset) else { return nil }
            return offset
        }
    }

    public subscript(publicKey: Data) -> Double {
        get { stored[publicKey.base64EncodedString()] ?? 0 }
        set { stored[publicKey.base64EncodedString()] = newValue == 0 ? nil : newValue }
    }
}
