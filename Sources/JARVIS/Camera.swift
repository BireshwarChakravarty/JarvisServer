import AVFoundation
import Foundation
import JarvisCore
import Vision

/// The camera, when you switch it on: is someone at the Mac, is it you, and simple hand gestures.
/// Frames are looked at on this Mac a few times a second and never stored or sent anywhere.
final class Camera: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    static let shared = Camera()

    var onPresence: ((PresenceTracker.Event) -> Void)?
    var onGesture: ((Gesture) -> Void)?
    /// When the owner's face was last recognised.
    private(set) var ownerSeenAt = Date.distantPast
    private(set) var running = false
    private(set) var problem: String?

    private let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "jarvis.camera")
    private var frame = 0
    private var presence = PresenceTracker()
    private var gestures = GestureDebouncer()
    private var lastRecognised = Date.distantPast
    private var enrolling: (prints: [VNFeaturePrintObservation], done: ([VNFeaturePrintObservation]) -> Void)?
    private var owner: [VNFeaturePrintObservation] = []
    private var ownerThreshold: Double = 0
    private let storeURL = AppInfo.support.appendingPathComponent("face.data")

    static var permission: AVAuthorizationStatus { AVCaptureDevice.authorizationStatus(for: .video) }
    static var available: Bool { AVCaptureDevice.default(for: .video) != nil }

    override init() {
        super.init()
        loadOwner()
    }

    var knowsOwner: Bool { !owner.isEmpty }

    func start() {
        guard !running else { return }
        AVCaptureDevice.requestAccess(for: .video) { [weak self] ok in
            guard let self else { return }
            guard ok else { self.problem = "JARVIS isn't allowed to use the camera (System Settings › Privacy & Security › Camera)."; return }
            self.queue.async { self.configure() }
        }
    }

    private func configure() {
        guard let device = AVCaptureDevice.default(for: .video), let input = try? AVCaptureDeviceInput(device: device) else {
            problem = "There's no camera on this Mac."
            return
        }
        session.beginConfiguration()
        session.sessionPreset = .vga640x480
        session.inputs.forEach { session.removeInput($0) }
        session.outputs.forEach { session.removeOutput($0) }
        if session.canAddInput(input) { session.addInput(input) }
        let out = AVCaptureVideoDataOutput()
        out.alwaysDiscardsLateVideoFrames = true
        out.setSampleBufferDelegate(self, queue: queue)
        if session.canAddOutput(out) { session.addOutput(out) }
        session.commitConfiguration()
        session.startRunning()
        running = true
        problem = nil
        Log.info("camera", "camera on (\(device.localizedName))")
    }

    func stop() {
        queue.async {
            self.session.stopRunning()
            self.running = false
            Log.info("camera", "camera off")
        }
    }

    // MARK: frames

    func captureOutput(_ output: AVCaptureOutput, didOutput sample: CMSampleBuffer, from connection: AVCaptureConnection) {
        frame += 1
        guard frame % 5 == 0, let pixels = CMSampleBufferGetImageBuffer(sample) else { return }    // ~6 a second
        let s = Settings.shared
        let faces = VNDetectFaceRectanglesRequest()
        let hands = VNDetectHumanHandPoseRequest()
        hands.maximumHandCount = 1
        var requests: [VNRequest] = [faces]
        if s.cameraGestures { requests.append(hands) }
        let handler = VNImageRequestHandler(cvPixelBuffer: pixels, orientation: .upMirrored)
        try? handler.perform(requests)
        let now = Date()
        let face = (faces.results ?? []).max { $0.boundingBox.width < $1.boundingBox.width }

        if let event = presence.feed(faceSeen: face != nil, at: now) {
            DispatchQueue.main.async { self.onPresence?(event) }
        }
        if let face, (enrolling != nil || (!owner.isEmpty && now.timeIntervalSince(lastRecognised) > 1.5)) {
            lastRecognised = now
            if let print = featurePrint(pixels, face: face.boundingBox) { recognise(print) }
        }
        if s.cameraGestures, let obs = (hands.results ?? []).first, let hand = joints(obs),
           let g = gestures.feed(Gesture.classify(hand), at: now) {
            Log.info("camera", "gesture: \(g.rawValue)")
            DispatchQueue.main.async { self.onGesture?(g) }
        } else if s.cameraGestures {
            _ = gestures.feed(nil, at: now)
        }
    }

    private func joints(_ o: VNHumanHandPoseObservation) -> Gesture.Hand? {
        guard let all = try? o.recognizedPoints(.all) else { return nil }
        let names: [(VNHumanHandPoseObservation.JointName, String)] = [
            (.wrist, "wrist"), (.thumbTip, "thumbTip"), (.thumbIP, "thumbIp"), (.thumbMP, "thumbMp"),
            (.indexTip, "indexTip"), (.indexPIP, "indexPip"), (.indexMCP, "indexMcp"),
            (.middleTip, "middleTip"), (.middlePIP, "middlePip"), (.middleMCP, "middleMcp"),
            (.ringTip, "ringTip"), (.ringPIP, "ringPip"), (.ringMCP, "ringMcp"),
            (.littleTip, "littleTip"), (.littlePIP, "littlePip"), (.littleMCP, "littleMcp"),
        ]
        var h: Gesture.Hand = [:]
        for (j, n) in names { if let p = all[j], p.confidence > 0.3 { h[n] = .init(Double(p.location.x), Double(p.location.y)) } }
        return h.count >= 14 ? h : nil
    }

    // MARK: recognising the owner

    private func featurePrint(_ pixels: CVPixelBuffer, face: CGRect) -> VNFeaturePrintObservation? {
        let r = VNGenerateImageFeaturePrintRequest()
        // a little around the face, so the crop is stable
        let pad = face.insetBy(dx: -face.width * 0.2, dy: -face.height * 0.2).intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
        r.regionOfInterest = pad
        try? VNImageRequestHandler(cvPixelBuffer: pixels, orientation: .upMirrored).perform([r])
        return r.results?.first
    }

    private func recognise(_ print: VNFeaturePrintObservation) {
        if var e = enrolling {
            e.prints.append(print)
            enrolling = e
            if e.prints.count >= 12 {
                enrolling = nil
                let done = e.done, prints = e.prints
                DispatchQueue.main.async { done(prints) }
            }
            return
        }
        let distances: [Double] = owner.compactMap { o in
            var d: Float = 0
            return (try? print.computeDistance(&d, to: o)) != nil ? Double(d) : nil
        }
        if FaceMatch.isOwner(distances: distances, threshold: ownerThreshold) { ownerSeenAt = Date() }
    }

    /// Learns the owner's face from a dozen looks over a few seconds.
    func learnOwner(_ done: @escaping (Bool) -> Void) {
        guard running else { done(false); return }
        queue.async {
            self.enrolling = ([], { prints in
                var dists: [Double] = []
                for i in prints.indices { for j in prints.indices where j > i {
                    var d: Float = 0
                    if (try? prints[i].computeDistance(&d, to: prints[j])) != nil { dists.append(Double(d)) }
                } }
                self.owner = prints
                self.ownerThreshold = FaceMatch.threshold(selfDistances: dists)
                self.saveOwner()
                Log.info("camera", String(format: "learnt the owner's face (%d looks, threshold %.3f)", prints.count, self.ownerThreshold))
                done(true)
            })
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 15) { [weak self] in
            self?.queue.async { if self?.enrolling != nil { self?.enrolling = nil; DispatchQueue.main.async { done(false) } } }
        }
    }

    func forgetOwner() {
        owner = []
        try? FileManager.default.removeItem(at: storeURL)
    }

    /// The owner was seen in the last `seconds`.
    func ownerPresent(within seconds: Double = 60) -> Bool { Date().timeIntervalSince(ownerSeenAt) < seconds }

    private func saveOwner() {
        guard let data = try? NSKeyedArchiver.archivedData(withRootObject: ["prints": owner, "threshold": ownerThreshold] as NSDictionary, requiringSecureCoding: true) else { return }
        try? data.write(to: storeURL, options: .atomic)
    }

    private func loadOwner() {
        guard let data = try? Data(contentsOf: storeURL),
              let dict = try? NSKeyedUnarchiver.unarchivedObject(ofClasses: [NSDictionary.self, NSArray.self, NSNumber.self, VNFeaturePrintObservation.self], from: data) as? NSDictionary,
              let prints = dict["prints"] as? [VNFeaturePrintObservation], let thr = dict["threshold"] as? Double else { return }
        owner = prints
        ownerThreshold = thr
    }
}
