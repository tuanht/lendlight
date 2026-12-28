import Foundation

/// The display size that the user picked for each iMac, by the iMac's public key.
public struct SavedSizes: Sendable {
    /// For `UserDefaults`: width and height under the key in Base64.
    public private(set) var stored: [String: [Int]]

    /// `stored` is what `UserDefaults` returned. Anything unreadable in it is left out.
    public init(stored: Any?) {
        self.stored = (stored as? [String: Any] ?? [:]).compactMapValues { value in
            guard let sides = value as? [Int], sides.count == 2, sides.allSatisfy({ $0 > 0 }) else { return nil }
            return sides
        }
    }

    public subscript(publicKey: Data) -> DisplaySize? {
        get { stored[publicKey.base64EncodedString()].map { DisplaySize(width: $0[0], height: $0[1]) } }
        set { stored[publicKey.base64EncodedString()] = newValue.map { [$0.width, $0.height] } }
    }
}
