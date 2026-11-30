import AVFoundation
import Foundation
import JarvisCore

/// The 3.5 and 3.6 checks that can run without a camera or a home.
extension SelfTest {
    static func camera() async {
        let hand: Gesture.Hand = ["wrist": .init(0.5, 0.2),
            "indexMcp": .init(0.44, 0.4), "indexPip": .init(0.44, 0.5), "indexTip": .init(0.44, 0.62),
            "middleMcp": .init(0.5, 0.4), "middlePip": .init(0.5, 0.5), "middleTip": .init(0.5, 0.62),
            "ringMcp": .init(0.56, 0.4), "ringPip": .init(0.56, 0.5), "ringTip": .init(0.56, 0.62),
            "littleMcp": .init(0.61, 0.4), "littlePip": .init(0.61, 0.5), "littleTip": .init(0.61, 0.62),
            "thumbMp": .init(0.4, 0.3), "thumbIp": .init(0.34, 0.36), "thumbTip": .init(0.28, 0.42)]
        let logic = Gesture.classify(hand) == .openPalm
        if Camera.available {
            record("camera", logic ? .pass : .fail, "a camera is present; gesture logic \(logic ? "ok" : "wrong")")
        } else {
            record("camera", logic ? .skip : .fail, "no camera on this Mac (gesture, presence and face-match logic are unit-tested)")
        }
    }

    static func home() async {
        let kit = ToolKit(memory: Memory(url: tempDir().appendingPathComponent("m9.json")), timers: Timers())
        let (t, err) = await kit.run("home", ["list": true], caller: .local)
        let ok = !err && (t.contains("Home shortcuts") || t.contains("no home shortcuts"))
        let match = ShortcutMatch.best("turn off the living room lights", among: ["Living Room Lights On", "Living Room Lights Off"]) == "Living Room Lights Off"
        record("home", ok && match ? .pass : .fail, "\(t.prefix(200)); matching \(match ? "ok" : "wrong")")
    }
}
