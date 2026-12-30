import Foundation

/// The live numbers of the connection to the iMac, and how the main window words them.
public struct Performance: Equatable, Sendable {
    /// What one second of a picture was like.
    public struct Second: Equatable, Sendable {
        /// The median from when macOS shows a frame until the iMac shows it. Nil without a confirmed frame.
        public var delay: TimeInterval?
        /// The frames that the iMac confirmed.
        public var shown: Int
        /// Of the frames sent.
        public var bytes: Int

        public init(delay: TimeInterval?, shown: Int, bytes: Int) {
            self.delay = delay
            self.shown = shown
            self.bytes = bytes
        }
    }

    public struct Row: Equatable, Identifiable, Sendable {
        public let name: String, value: String
        public var id: String { name }
    }

    public var cableSpeed: CableSpeed
    /// Nil without a picture.
    public var second: Second?

    public init(cableSpeed: CableSpeed = .measuring, second: Second? = nil) {
        self.cableSpeed = cableSpeed
        self.second = second
    }

    public var rows: [Row] {
        var rows = [Row(name: "Cable speed", value: cableSpeed.text)]
        guard let second else { return rows }
        let delay = second.delay.map { "\(whole($0 * 1000)) ms" } ?? "–"
        let megabits = Double(second.bytes) * 8 / 1e6
        rows.append(Row(name: "Picture delay", value: delay))
        rows.append(Row(name: "Frame rate", value: "\(second.shown) fps"))
        rows.append(Row(name: "Data sent", value: "\(whole(megabits)) Mbit/s"))
        return rows
    }
}

extension CableSpeed {
    public var text: String {
        switch self {
        case .measuring: return "Measuring…"
        case .unknown: return "–"
        case .outdated: return "Update Lendlight Display"
        case .measured(let bitsPerSecond):
            let gigabits = bitsPerSecond / 1e9
            // Rounded first, so that 9.96 reads as 10 and not as 10.0.
            let tenths = (gigabits * 10).rounded() / 10
            return tenths < 10 ? String(format: "%.1f Gbit/s", tenths) : "\(whole(gigabits)) Gbit/s"
        }
    }
}

/// Without decimals, and with the digits grouped as in English, because the app is in English.
private func whole(_ value: Double) -> String {
    Int(value.rounded()).formatted(.number.locale(Locale(identifier: "en_US")))
}
