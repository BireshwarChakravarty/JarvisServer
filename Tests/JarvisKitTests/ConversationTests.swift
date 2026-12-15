import Foundation
import Testing
@testable import JarvisKit

/// Walks the conversation through real situations and checks what he does at each step.
@Suite struct ConversationRules {
    var c = Conversation()
    var t: Double = 100

    mutating func go(_ i: Conversation.Input, after dt: Double = 0.1) -> [Conversation.Effect] {
        t += dt
        return c.handle(i, now: t)
    }

    /// Wakes him and completes the connection.
    mutating func wake() {
        _ = go(.heardOnMac("Jarvis what's on today"))
        _ = go(.live(.ready))
    }

    @Test mutating func nothingLeavesTheMacUntilHisName() {
        #expect(go(.heardOnMac("the weather is lovely")) == [])
        #expect(c.phase == .standby)
        #expect(go(.tick, after: 60) == [])
    }

    @Test mutating func hisNameOpensTheVoiceAndThenTheMicrophone() {
        #expect(go(.heardOnMac("Jarvis what's on today")) == [.connectLive(resume: nil)])
        #expect(c.phase == .listening)
        // the microphone opens only once the voice is ready to hear it
        #expect(go(.live(.ready)) == [.streamMic(true)])
        // a second "Jarvis" while connecting or talking doesn't reconnect
        #expect(go(.heardOnMac("Jarvis")) == [])
    }

    @Test mutating func aWholeExchange() {
        wake()
        _ = go(.live(.heard("What's on today?")))
        #expect(c.heard == "What's on today?")
        _ = go(.live(.userStopped))
        #expect(c.phase == .thinking)
        let pcm = Data([1, 2])
        #expect(go(.live(.audio(pcm))) == [.play(pcm)])
        #expect(c.phase == .speaking)
        _ = go(.live(.said("Two meetings, sir.")))
        _ = go(.live(.turnComplete))
        #expect(c.phase == .speaking)                 // still playing what he said
        _ = go(.playbackDrained)
        #expect(c.phase == .listening)                // waiting for a follow-up
        // a follow-up is a new request: the old words clear
        _ = go(.live(.heard("And tomorrow?")))
        #expect(c.heard == "And tomorrow?")
        #expect(c.said == "")
    }

    @Test mutating func talkingOverHimStopsHimAtOnce() {
        wake()
        _ = go(.live(.audio(Data([1]))))
        #expect(go(.live(.interrupted)) == [.stopPlayback])
        #expect(c.phase == .listening)
    }

    @Test mutating func stopSilencesHimAndHeListens() {
        wake()
        _ = go(.live(.audio(Data([1]))))
        #expect(go(.hush) == [.stopPlayback])
        #expect(c.phase == .listening)
        #expect(go(.hush) == [])                       // nothing to stop
    }

    @Test mutating func aTimerEndingIsSaidUnprompted() {
        #expect(go(.announce("The tea timer has finished.")) == [.connectLive(resume: nil)])
        #expect(c.phase == .thinking)
        let fx = go(.live(.ready))
        #expect(fx.contains(.streamMic(true)))       // you can answer him
        guard case .voice(.text(let note))? = fx.last else { Issue.record("no note sent"); return }
        #expect(note.contains("The tea timer has finished."))
        #expect(note.contains("Not from the user"))
    }

    @Test mutating func mutedMeansNoAnnouncements() {
        _ = go(.mute(true))
        #expect(go(.announce("The tea timer has finished.")) == [])
    }

    @Test mutating func aQuietSpellEndsTheConversationAndClosesTheMicrophone() {
        wake()
        _ = go(.live(.audio(Data([1]))))
        _ = go(.live(.turnComplete))
        _ = go(.playbackDrained)
        #expect(go(.tick, after: 3) == [])            // too soon
        let fx = go(.tick, after: 9)
        #expect(fx.first == .streamMic(false))
        #expect(fx.contains(.disconnectLive))
        #expect(c.phase == .standby)
    }

    @Test mutating func workRunsInTheBackgroundAndItsResultComesBack() throws {
        wake()
        let call = Live.ToolCall(id: "c1", name: "do_task", args: ["request": "Move the 15:00 meeting to 16:00."])
        #expect(go(.live(.toolCall(call))) == [.startJob(id: "c1", request: "Move the 15:00 meeting to 16:00.")])
        #expect(c.jobs.first?.status == .working)
        _ = go(.brain(jobID: "c1", .tool(name: "Calendar")))
        #expect(c.jobs.first?.step == "Calendar")
        // he's talking about something else when it finishes: it's said once he's free
        _ = go(.live(.audio(Data([1]))))
        let fx = go(.brain(jobID: "c1", .done(result: "Moved to 16:00.", ok: true)))
        #expect(fx == [.voice(.toolResult(id: "c1", name: "do_task", result: ["ok": true, "result": "Moved to 16:00."], scheduling: .whenIdle))])
        #expect(c.jobs.first?.status == .done)
    }

    @Test mutating func aResultArrivingWhileYouWaitIsSaidAtOnce() throws {
        wake()
        _ = go(.live(.toolCall(.init(id: "c2", name: "do_task", args: ["request": "x"]))))
        _ = go(.live(.turnComplete))
        let fx = go(.brain(jobID: "c2", .done(result: "Done.", ok: true)))
        #expect(fx == [.voice(.toolResult(id: "c2", name: "do_task", result: ["ok": true, "result": "Done."], scheduling: .interrupt))])
    }

    @Test mutating func backgroundWorkKeepsTheVoiceConnectedAfterTheConversation() {
        wake()
        _ = go(.live(.toolCall(.init(id: "c3", name: "do_task", args: ["request": "x"]))))
        _ = go(.live(.turnComplete))
        let fx = go(.tick, after: 20)
        #expect(fx.contains(.streamMic(false)))
        #expect(!fx.contains(.disconnectLive))        // the result still has to be said
        #expect(c.phase == .standby)
    }

    @Test mutating func aFailedJobIsReportedNotHidden() throws {
        wake()
        _ = go(.live(.toolCall(.init(id: "c4", name: "do_task", args: ["request": "x"]))))
        let fx = go(.brainFailed(jobID: "c4", reason: "Claude Code isn't signed in."))
        #expect(fx.count == 1)
        #expect(c.jobs.first?.status == .failed)
    }

    @Test mutating func unknownToolsAreRefused() throws {
        wake()
        let fx = go(.live(.toolCall(.init(id: "z", name: "format_disk", args: [:]))))
        #expect(fx == [.voice(.toolResult(id: "z", name: "format_disk", result: ["ok": false, "error": "No such tool."], scheduling: nil))])
        #expect(c.jobs.isEmpty)
    }

    @Test mutating func quickHandsRunInTheAppAndAnswerAtOnce() throws {
        wake()
        let call = Live.ToolCall(id: "q1", name: "music", args: ["action": "pause"])
        #expect(go(.live(.toolCall(call))) == [.handsCall(id: "q1", name: "music", args: ["action": "pause"])])
        #expect(c.jobs.isEmpty)                         // no brain involved
        #expect(go(.handsResult(id: "q1", reply: MCP.Reply("Done."))) ==
                [.voice(.toolResult(id: "q1", name: "music", result: ["ok": true, "result": "Done."], scheduling: nil))])
        _ = go(.live(.toolCall(.init(id: "q2", name: "weather", args: [:]))))
        #expect(go(.handsResult(id: "q2", reply: .error("No city."))) ==
                [.voice(.toolResult(id: "q2", name: "weather", result: ["ok": false, "error": "No city."], scheduling: nil))])
    }

    @Test func sendingIsNeverAQuickHand() {
        let quick = Set(Conversation.quickTools.map(\.name))
        #expect(quick.isDisjoint(with: Hands.tools.filter(\.confirm).map(\.name)))
        #expect(quick.count == 8)
        #expect(Conversation.voiceTools.first?.name == "do_task")
        // Gemini's form: upper-case types
        let music = Conversation.quickTools.first { $0.name == "music" }
        #expect(music?.parameters["type"]?.string == "OBJECT")
        #expect(music?.parameters["properties"]?["action"]?["type"]?.string == "STRING")
        #expect(Conversation.quickTools.first { $0.name == "now" }?.parameters["required"] == nil)
    }

    @Test mutating func theShortcutOpensTheConversationWithoutHisName() {
        #expect(go(.summon) == [.connectLive(resume: nil)])
        #expect(c.phase == .listening)
        #expect(go(.live(.ready)) == [.streamMic(true)])
        // pressed again: the conversation ends
        let fx = go(.summon)
        #expect(fx.first == .streamMic(false))
        #expect(fx.contains(.disconnectLive))
        #expect(c.phase == .standby)
    }

    @Test mutating func theShortcutWhileHeSpeaksStopsHim() {
        wake()
        _ = go(.live(.audio(Data([1]))))
        #expect(go(.summon) == [.stopPlayback])
        #expect(c.phase == .listening)
    }

    @Test mutating func cancelledJobsStop() {
        wake()
        _ = go(.live(.toolCall(.init(id: "c5", name: "do_task", args: ["request": "x"]))))
        #expect(go(.live(.toolCancelled(["c5"]))) == [.cancelJob(id: "c5")])
        #expect(c.jobs.first?.status == .failed)
    }

    @Test mutating func muteSilencesEverythingAndHisNameIsIgnored() {
        wake()
        _ = go(.live(.audio(Data([1]))))
        let fx = go(.mute(true))
        #expect(fx.contains(.streamMic(false)))
        #expect(fx.contains(.stopPlayback))
        #expect(c.phase == .off)
        _ = go(.liveClosed(reason: nil))
        #expect(go(.heardOnMac("Jarvis hello")) == [])
        _ = go(.mute(false))
        #expect(c.phase == .standby)
    }

    @Test mutating func typingWorksWithoutTheMicrophone() throws {
        #expect(go(.typed("  what's the time  ")) == [.connectLive(resume: nil)])
        #expect(c.phase == .thinking)
        let fx = go(.live(.ready))
        #expect(fx == [.streamMic(true), .voice(.text("what's the time"))])
    }

    @Test mutating func aDroppedConnectionResumesWhereItWas() {
        wake()
        _ = go(.live(.resumable(handle: "h1")))
        _ = go(.live(.heard("tell me")))
        let fx = go(.liveClosed(reason: nil))
        #expect(fx.contains(.streamMic(false)))
        #expect(fx.contains(.connectLive(resume: "h1")))
    }

    @Test mutating func aFailureDuringAConversationIsShown() {
        wake()
        _ = go(.liveClosed(reason: "No internet"))
        #expect(c.phase == .problem("No internet"))
    }
}

/// Without the Gemini voice (no key, no internet) he still hears, works and answers.
@Suite struct OfflineRules {
    var c: Conversation = { var c = Conversation(); c.voiceAvailable = false; return c }()
    var t: Double = 100

    mutating func go(_ i: Conversation.Input, after dt: Double = 0.1) -> [Conversation.Effect] {
        t += dt
        return c.handle(i, now: t)
    }

    @Test mutating func hearsTheWholeRequestThenWorksThenAnswers() {
        #expect(go(.heardOnMac("Jarvis what")) == [])            // no connection attempted
        #expect(c.phase == .listening)
        _ = go(.heardOnMac("Jarvis what time is it"))
        #expect(go(.tick, after: 0.5) == [])                      // still settling
        #expect(go(.tick, after: 1.0) == [.startJob(id: "local-1", request: "what time is it")])
        #expect(c.phase == .thinking)
        #expect(go(.brain(jobID: "local-1", .done(result: "It's 17:10, sir.", ok: true))) == [.speakLocally("It's 17:10, sir.")])
        #expect(c.phase == .speaking)
        #expect(c.said == "It's 17:10, sir.")
        _ = go(.playbackDrained)
        #expect(c.phase == .standby)
        // and his name works again afterwards
        _ = go(.heardOnMac("Jarvis open mail"))
        #expect(c.phase == .listening)
    }

    @Test mutating func hisNameAloneGoesBackToStandby() {
        _ = go(.heardOnMac("Jarvis"))
        #expect(go(.tick, after: 7) == [])
        #expect(c.phase == .standby)
    }

    @Test mutating func problemsAreSpokenNotHidden() {
        _ = go(.typed("open mail"))
        #expect(c.phase == .thinking)
        #expect(go(.brainFailed(jobID: "local-1", reason: "Claude Code isn't installed on this Mac.")) == [.speakLocally("Claude Code isn't installed on this Mac.")])
    }

    @Test mutating func offlineHeSaysItInTheMacsVoice() {
        #expect(go(.announce("The tea timer has finished.")) == [.speakLocally("The tea timer has finished.")])
        #expect(c.phase == .speaking)
        _ = go(.playbackDrained)
        #expect(c.phase == .standby)
    }

    @Test mutating func theShortcutWorksOfflineToo() {
        #expect(go(.summon) == [])
        #expect(c.phase == .listening)
        _ = go(.heardOnMac("what time is it"))
        #expect(go(.tick, after: 1.5) == [.startJob(id: "local-1", request: "what time is it")])
    }

    @Test mutating func typingWorksOffline() {
        #expect(go(.typed("what's the weather")) == [.startJob(id: "local-1", request: "what's the weather")])
    }
}
