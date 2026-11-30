import Foundation

/// Hand gestures from the 21 hand-joint positions the camera's hand-pose detection gives
/// (normalised image coordinates, y pointing up).
public enum Gesture: String, Equatable, Sendable {
    case openPalm       // "stop"
    case thumbsUp       // "yes"
    case thumbsDown     // "no"

    public struct Point: Equatable, Sendable {
        public let x: Double, y: Double
        public init(_ x: Double, _ y: Double) { self.x = x; self.y = y }
        func distance(_ o: Point) -> Double { ((x - o.x) * (x - o.x) + (y - o.y) * (y - o.y)).squareRoot() }
    }

    /// Joints by name: "wrist", and for each finger (thumb, index, middle, ring, little) "<finger>Tip",
    /// "<finger>Pip" (for the thumb, "thumbIp"), "<finger>Mcp" (thumb: "thumbMp").
    public typealias Hand = [String: Point]

    static let fingers = ["index", "middle", "ring", "little"]

    /// A finger is out when its tip is clearly further from the wrist than its middle joint.
    static func extended(_ h: Hand, _ f: String) -> Bool? {
        guard let w = h["wrist"], let tip = h["\(f)Tip"], let pip = h["\(f)Pip"] else { return nil }
        return tip.distance(w) > pip.distance(w) * 1.18
    }

    public static func classify(_ h: Hand) -> Gesture? {
        guard let w = h["wrist"], let tTip = h["thumbTip"], let tIp = h["thumbIp"], let tMp = h["thumbMp"] else { return nil }
        let states = fingers.compactMap { extended(h, $0) }
        guard states.count == 4 else { return nil }
        let out = states.filter { $0 }.count
        // the hand's size, so thresholds work near and far from the camera
        let scale = max(0.02, (h["middleMcp"] ?? w).distance(w))
        if out == 4 && tTip.distance(w) > tMp.distance(w) * 1.1 { return .openPalm }
        if out == 0 {
            let thumbOut = tTip.distance(tMp) > scale * 0.45
            let knuckles = fingers.compactMap { h["\($0)Mcp"]?.y }
            guard thumbOut, let top = knuckles.max(), let bottom = knuckles.min() else { return nil }
            if tTip.y > top + scale * 0.3 && tTip.y > tIp.y { return .thumbsUp }
            if tTip.y < bottom - scale * 0.3 && tTip.y < tIp.y { return .thumbsDown }
        }
        return nil
    }
}

/// Turns a stream of per-frame guesses into deliberate gestures: the same one held for a moment.
public struct GestureDebouncer: Sendable {
    public var hold: TimeInterval = 0.45
    public var cooldown: TimeInterval = 1.5
    private var current: Gesture?
    private var since = Date.distantPast
    private var lastFired = Date.distantPast

    public init() {}

    public mutating func feed(_ g: Gesture?, at now: Date) -> Gesture? {
        if g != current { current = g; since = now; return nil }
        guard let g, now.timeIntervalSince(since) >= hold, now.timeIntervalSince(lastFired) >= cooldown else { return nil }
        lastFired = now
        since = now.addingTimeInterval(10_000)          // fire once per hold
        return g
    }
}

/// Whether someone is at the Mac, from face sightings: arrives after a steady second, leaves after a
/// while unseen (people look away; that isn't leaving).
public struct PresenceTracker: Sendable {
    public enum Event: Equatable, Sendable { case arrived, left }
    public var arriveAfter: TimeInterval = 1.0
    public var leaveAfter: TimeInterval = 45
    public private(set) var present = false
    private var firstSeen: Date?
    private var lastSeen = Date.distantPast

    public init() {}

    public mutating func feed(faceSeen: Bool, at now: Date) -> Event? {
        if faceSeen {
            lastSeen = now
            if firstSeen == nil { firstSeen = now }
            if !present, let f = firstSeen, now.timeIntervalSince(f) >= arriveAfter { present = true; return .arrived }
        } else {
            if now.timeIntervalSince(lastSeen) > 2 { firstSeen = nil }
            if present && now.timeIntervalSince(lastSeen) >= leaveAfter { present = false; return .left }
        }
        return nil
    }

    public var secondsSinceSeen: (Date) -> TimeInterval { { $0.timeIntervalSince(lastSeen) } }
}

/// Recognising the owner's face from feature-print distances (smaller = more alike).
public enum FaceMatch {
    /// A threshold from the distances between the owner's own enrolment pictures.
    public static func threshold(selfDistances: [Double]) -> Double {
        guard !selfDistances.isEmpty else { return 0 }
        let sorted = selfDistances.sorted()
        let p90 = sorted[min(sorted.count - 1, Int(Double(sorted.count) * 0.9))]
        return p90 * 1.35
    }

    public static func isOwner(distances: [Double], threshold: Double) -> Bool {
        guard let best = distances.min() else { return false }
        return best <= threshold
    }
}
