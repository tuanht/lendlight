import Foundation

// The numbers in this file are the wire format, so never renumber them.

public enum GesturePhase: UInt8, Sendable {
    case none, mayBegin, began, changed, ended, cancelled
}

/// One scroll event of macOS, with everything that apps read from it.
public struct ScrollStep: Equatable, Sendable {
    public var lineX, lineY: Int32
    public var pointX, pointY, fixedX, fixedY: Double
    /// From a trackpad. A mouse wheel moves in lines.
    public var isContinuous: Bool
    /// `momentum` is the run-out after the fingers have left the trackpad.
    public var phase, momentum: GesturePhase

    public init(lineX: Int32, lineY: Int32, pointX: Double, pointY: Double, fixedX: Double, fixedY: Double,
                isContinuous: Bool, phase: GesturePhase, momentum: GesturePhase) {
        self.lineX = lineX
        self.lineY = lineY
        self.pointX = pointX
        self.pointY = pointY
        self.fixedX = fixedX
        self.fixedY = fixedY
        self.isContinuous = isContinuous
        self.phase = phase
        self.momentum = momentum
    }
}

public enum GestureKind: UInt8, CaseIterable, Sendable {
    case magnify, rotate
    /// A double tap with two fingers. It is a single step, so `GestureEvent.read` has to report it with the phase `none`,
    /// whatever phase macOS puts on it. `GesturePhases` drops it with any other.
    case smartMagnify
    case swipeSideways, swipeUpDown, spread

    /// The Dock reacts to it, and not the app under the pointer.
    public var isForDock: Bool { amountIsProgress }

    /// The amount is how far it has come since it began. For the others, it is what the one step adds.
    public var amountIsProgress: Bool {
        switch self {
        case .swipeSideways, .swipeUpDown, .spread: true
        case .magnify, .rotate, .smartMagnify: false
        }
    }
}

/// One event of a gesture on the trackpad.
public struct GestureStep: Equatable, Sendable {
    public let kind: GestureKind
    public let phase: GesturePhase
    /// Positive for right, up, zoom in and spread apart, whatever the version of macOS. Right is the space on the right.
    /// 1 is a whole space for a swipe, twice the size for a pinch, and a degree against the clock for a rotation.
    public let amount: Double
    public let velocityX, velocityY: Double

    public init(kind: GestureKind, phase: GesturePhase, amount: Double, velocityX: Double, velocityY: Double) {
        self.kind = kind
        self.phase = phase
        self.amount = amount
        self.velocityX = velocityX
        self.velocityY = velocityY
    }
}

public enum ScreenEdge: UInt8, Sendable {
    case left, right, top, bottom

    public var opposite: ScreenEdge {
        switch self {
        case .left: .right
        case .right: .left
        case .top: .bottom
        case .bottom: .top
        }
    }
}

/// What the two Macs tell each other while one controls the other. A text made from one names only its kind, because
/// the keys are what the user types.
public enum InputEvent: Equatable, Sendable {
    /// From the Mac: control begins. `edge` is the Mac's edge that the pointer went through, and `position` the place
    /// that `EdgeCrossing` gave. Without a place, the pointer crossed no edge, and the iMac's stays where it is.
    case enter(edge: ScreenEdge, position: Double?)
    /// In points, after the Mac's own acceleration.
    case move(dx: Double, dy: Double)
    case button(number: UInt8, isDown: Bool, clickCount: UInt8)
    case scroll(ScrollStep)
    /// `usage` is a USB usage code, with the page in the upper 16 bits.
    case key(usage: UInt32, isDown: Bool, isRepeat: Bool)
    case releaseAll
    /// From both, every `InputDefaults.aliveEvery`.
    case alive
    /// From the iMac: the packet with this number was played.
    case played(sequence: UInt32)
    /// From the iMac: the pointer went back through the edge.
    case pushedBack(position: Double)
    /// From the iMac: its user ended control.
    case stopped
    case gesture(GestureStep)
}

extension InputEvent: WithoutContent {
    var kind: String {
        switch self {
        case .enter: "enter"
        case .move: "move"
        case .button: "button"
        case .scroll: "scroll"
        case .key: "key"
        case .releaseAll: "releaseAll"
        case .alive: "alive"
        case .played: "played"
        case .pushedBack: "pushedBack"
        case .stopped: "stopped"
        case .gesture: "gesture"
        }
    }
}

extension InputEvent {
    /// Whether this side may send it.
    public func isFrom(_ side: Credentials.Side) -> Bool {
        switch self {
        case .enter, .move, .button, .scroll, .key, .releaseAll, .gesture: side == .sender
        case .played, .pushedBack, .stopped: side == .receiver
        case .alive: true
        }
    }
}

/// What `SealedInput` seals: one event, with its number and the sender's time.
public struct InputPacket: Equatable, Sendable {
    static let mostBytes = 256
    /// Far above any real movement in points, and low enough that sums of these stay exact enough.
    static let farthest = 1_000_000.0
    /// Stands for no position in `enter`.
    static let noPosition = -1.0

    public let sequence: UInt32
    public let nanos: UInt64
    public let event: InputEvent

    public init(sequence: UInt32, nanos: UInt64, event: InputEvent) {
        self.sequence = sequence
        self.nanos = nanos
        self.event = event
    }

    public func encoded() -> Data {
        var bytes = Data()
        func put<T: FixedWidthInteger>(_ value: T) {
            withUnsafeBytes(of: value.littleEndian) { bytes.append(contentsOf: $0) }
        }
        func put(_ value: Double) { put(value.bitPattern) }
        func put(_ value: Bool) { put(value ? 1 : 0 as UInt8) }
        func start(_ kind: UInt8) {
            put(kind)
            put(sequence)
            put(nanos)
        }
        switch event {
        case .enter(let edge, let position):
            start(1)
            put(edge.rawValue)
            put(position ?? Self.noPosition)
        case .move(let dx, let dy):
            start(2)
            put(dx)
            put(dy)
        case .button(let number, let isDown, let clickCount):
            start(3)
            put(number)
            put(isDown)
            put(clickCount)
        case .scroll(let step):
            start(4)
            put(step.lineX)
            put(step.lineY)
            put(step.pointX)
            put(step.pointY)
            put(step.fixedX)
            put(step.fixedY)
            put(step.isContinuous)
            put(step.phase.rawValue)
            put(step.momentum.rawValue)
        case .key(let usage, let isDown, let isRepeat):
            start(5)
            put(usage)
            put(isDown)
            put(isRepeat)
        case .releaseAll:
            start(6)
        case .alive:
            start(7)
        case .played(let sequence):
            start(8)
            put(sequence)
        case .pushedBack(let position):
            start(9)
            put(position)
        case .stopped:
            start(10)
        case .gesture(let step):
            start(11)
            put(step.kind.rawValue)
            put(step.phase.rawValue)
            put(step.amount)
            put(step.velocityX)
            put(step.velocityY)
        }
        return bytes
    }

    /// The bytes come from another device, so every value is checked.
    public init(decoding data: Data) throws {
        guard data.count <= Self.mostBytes else { throw WireError.malformed }
        var rest = data
        func get<T: FixedWidthInteger>(_ type: T.Type = T.self) throws -> T {
            let size = MemoryLayout<T>.size
            guard rest.count >= size else { throw WireError.malformed }
            defer { rest = rest.dropFirst(size) }
            return rest.withUnsafeBytes { T(littleEndian: $0.loadUnaligned(as: T.self)) }
        }
        func number(in range: ClosedRange<Double>) throws -> Double {
            let value = Double(bitPattern: try get())
            // False for NaN too.
            guard range.contains(value) else { throw WireError.malformed }
            return value
        }
        func distance() throws -> Double { try number(in: -Self.farthest ... Self.farthest) }
        func position() throws -> Double { try number(in: 0 ... 1) }
        func positionIfAny() throws -> Double? {
            let value = try number(in: Self.noPosition ... 1)
            guard value != Self.noPosition else { return nil }
            guard value >= 0 else { throw WireError.malformed }
            return value
        }
        func value<Value: RawRepresentable>(_ type: Value.Type = Value.self) throws -> Value where Value.RawValue == UInt8 {
            guard let value = Value(rawValue: try get()) else { throw WireError.malformed }
            return value
        }
        func flag() throws -> Bool {
            switch try get(UInt8.self) {
            case 0: false
            case 1: true
            default: throw WireError.malformed
            }
        }

        let kind = try get(UInt8.self)
        sequence = try get()
        nanos = try get()
        switch kind {
        case 1: event = .enter(edge: try value(), position: try positionIfAny())
        case 2: event = .move(dx: try distance(), dy: try distance())
        case 3: event = .button(number: try get(), isDown: try flag(), clickCount: try get())
        case 4:
            event = .scroll(ScrollStep(lineX: try get(), lineY: try get(), pointX: try distance(), pointY: try distance(),
                                       fixedX: try distance(), fixedY: try distance(), isContinuous: try flag(),
                                       phase: try value(), momentum: try value()))
        case 5: event = .key(usage: try get(), isDown: try flag(), isRepeat: try flag())
        case 6: event = .releaseAll
        case 7: event = .alive
        case 8: event = .played(sequence: try get())
        case 9: event = .pushedBack(position: try position())
        case 10: event = .stopped
        case 11:
            event = .gesture(GestureStep(kind: try value(), phase: try value(), amount: try distance(),
                                         velocityX: try distance(), velocityY: try distance()))
        default: throw WireError.malformed
        }
        guard rest.isEmpty else { throw WireError.malformed }
    }
}

extension InputPacket: WithoutContent {
    var kind: String { "InputPacket(\(event.kind))" }
}
