#if os(macOS)
import AppKit
import JarvisKit
import ScreenCaptureKit
import UniformTypeIdentifiers

/// `JARVIS --photos <folder>`: shows each moment of a conversation in the real window (sample
/// words, real rendering) and photographs it, so every build can be looked at before it ships.
@MainActor
enum Photos {
    struct Moment {
        let name: String
        let phase: Phase
        let heard: String
        let said: String
        let jobs: [Job]
        let level: Float
    }

    static let moments: [Moment] = {
        let asked = "What's on my calendar this afternoon, and will it rain?"
        let working = Job(id: "1", request: "Check this afternoon's calendar", status: .working, step: "mcp__jarvis__calendar")
        var done = working; done.status = .done
        let weather = Job(id: "2", request: "Rain forecast for this afternoon", status: .done)
        return [
            Moment(name: "standby", phase: .standby, heard: "", said: "", jobs: [], level: 0),
            Moment(name: "listening", phase: .listening, heard: asked, said: "", jobs: [], level: 0.7),
            Moment(name: "thinking", phase: .thinking, heard: asked, said: "", jobs: [working], level: 0),
            Moment(name: "speaking", phase: .speaking, heard: asked,
                   said: "Two meetings, sir: the design review at fourteen thirty, and a call with Priya at sixteen hundred. Light rain from about five, so take an umbrella.",
                   jobs: [done, weather], level: 0.75),
            Moment(name: "off", phase: .off, heard: "", said: "", jobs: [], level: 0),
            Moment(name: "problem", phase: .problem("No internet connection."), heard: asked, said: "", jobs: [], level: 0),
        ]
    }()

    static func take(window: NSWindow, conductor: Conductor, screen: Screen, setup: SetupModel,
                     appearance: Appearance, into folder: URL) async {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var failed = 0
        func shoot(_ name: String, _ w: NSWindow? = nil) async {
            try? await Task.sleep(for: .seconds(1.6))           // let colours and words settle
            if let img = await capture(w ?? window) {
                SelfTest.save(img, folder.appendingPathComponent("\(name).png"))
                print("photographed \(name) (\(img.width)×\(img.height))")
            } else {
                failed += 1
                print("FAIL could not photograph \(name)")
            }
        }
        // every look, in the moments that show it best
        for theme in Theme.all {
            appearance.theme = theme
            for m in moments where ["standby", "listening", "thinking", "speaking"].contains(m.name) {
                conductor.preview(m.phase, heard: m.heard, said: m.said, jobs: m.jobs, level: m.level)
                await shoot("window-\(theme.id.rawValue)-\(m.name)")
            }
        }
        appearance.theme = .arc
        for m in moments where ["off", "problem"].contains(m.name) {
            conductor.preview(m.phase, heard: m.heard, said: m.said, jobs: m.jobs, level: m.level)
            await shoot("window-arc-\(m.name)")
        }
        // the countdown before something is sent
        let thinking = moments[2]
        conductor.preview(thinking.phase, heard: "Tell Sam I'm running ten minutes late.", said: "", jobs: thinking.jobs, level: 0)
        conductor.hands.preview("Message to Sam", "“Running about ten minutes late, sorry. See you soon.”")
        await shoot("window-arc-countdown")
        // the island at the top of the screen, while he speaks and while something waits to be sent
        let island = Island(conductor: conductor, appearance: appearance)
        let speaking = moments[3]
        conductor.hands.preview(nil)
        conductor.preview(speaking.phase, heard: speaking.heard, said: speaking.said, jobs: speaking.jobs, level: speaking.level)
        await shoot("island-arc-speaking", island.showForPhoto())
        appearance.theme = Theme.of(.dotMatrix)
        conductor.hands.preview("Message to Sam", "“Running about ten minutes late, sorry. See you soon.”")
        await shoot("island-dots-countdown", island.showForPhoto())
        conductor.hands.preview(nil)
        island.hide()
        appearance.theme = .arc
        // first-run setup, each step as it looks part-way through
        screen.setup = setup
        let steps: [(String, SetupModel.Step, () -> Void)] = [
            ("welcome", .welcome, {}),
            ("you", .you, { setup.settings.city = "London" }),
            ("look", .look, {}),
            ("hearing", .hearing, { setup.hearing = .ok("He can hear you, and won't hear himself.") }),
            ("voice", .voice, { setup.voice = .ok("Connected, and he said hello.") }),
            ("brain", .brain, { setup.brain = .failed("Claude Code isn't signed in. Open Terminal, run claude, type /login, then check again.") }),
            ("hands", .hands, {}),
            ("try", .tryIt, { setup.name = .working }),
        ]
        for (name, step, prepare) in steps {
            setup.step = step
            prepare()
            await shoot("setup-\(name)")
        }
        // the look step in the other looks too
        setup.step = .look
        for theme in Theme.all where theme.id != .arc {
            appearance.theme = theme
            await shoot("setup-look-\(theme.id.rawValue)")
        }
        appearance.theme = .arc
        exit(failed == 0 ? 0 : 1)
    }

    static func capture(_ window: NSWindow) async -> CGImage? {
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            guard let w = content.windows.first(where: { $0.windowID == CGWindowID(window.windowNumber) }) else {
                print("window not found among \(content.windows.count) windows"); return nil
            }
            let filter = SCContentFilter(desktopIndependentWindow: w)
            let config = SCStreamConfiguration()
            let scale = window.backingScaleFactor
            config.width = Int(w.frame.width * scale)
            config.height = Int(w.frame.height * scale)
            config.showsCursor = false
            return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        } catch {
            print("capture failed: \(error.localizedDescription)")
            return nil
        }
    }
}
#endif
