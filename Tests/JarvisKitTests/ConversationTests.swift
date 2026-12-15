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

    /// "Jarvis, what's on today?", heard and settled into a job.
    mutating func ask(_ request: String = "what's on today") -> [Conversation.Effect] {
        _ = go(.heard("Jarvis \(request)"))
        return go(.tick, after: 1.5)
    }

    @Test mutating func nothingHappensUntilHisName() {
        #expect(go(.heard("the weather is lovely")) == [])
        #expect(c.phase == .standby)
        #expect(go(.tick, after: 60) == [])
    }

    @Test mutating func hisNameStartsListeningAndTheSettledRequestGoesToTheBrain() {
        #expect(go(.heard("Jarvis what")) == [])
        #expect(c.phase == .listening)
        _ = go(.heard("Jarvis what time is it"))
        #expect(go(.tick, after: 0.5) == [])                      // still settling
        #expect(go(.tick, after: 1.0) == [.startJob(id: "job-1", request: "what time is it")])
        #expect(c.phase == .thinking)
        #expect(c.heard == "what time is it")
    }

    @Test mutating func heSpeaksEachSentenceAsSoonAsItsWritten() {
        _ = ask()
        #expect(go(.brain(jobID: "job-1", .text("One moment, "))) == [])
        #expect(go(.brain(jobID: "job-1", .text("sir. "))) == [.say("One moment, sir.")])
        #expect(c.phase == .speaking)
        #expect(go(.brain(jobID: "job-1", .tool(name: "mcp__jarvis__calendar_events"))) == [])
        #expect(c.jobs.first?.step == "mcp__jarvis__calendar_events")
        _ = go(.brain(jobID: "job-1", .text("Two meet")))
        _ = go(.brain(jobID: "job-1", .text("ings, at 14:30 and 16:00.")))
        #expect(go(.brain(jobID: "job-1", .done(result: "Two meetings, at 14:30 and 16:00.", ok: true))) == [.say("Two meetings, at 14:30 and 16:00.")])
        #expect(c.said == "One moment, sir. Two meetings, at 14:30 and 16:00.")
        #expect(c.jobs.first?.status == .done)
        // when he's finished talking he listens for a follow-up, without his name
        #expect(go(.playbackDrained) == [.freshEars])
        #expect(c.phase == .listening)
        _ = go(.heard("and tomorrow"), after: 1)
        #expect(go(.tick, after: 1.5) == [.startJob(id: "job-2", request: "and tomorrow")])
    }

    @Test mutating func wordsBeforeAToolAreSaidAtOnce() {
        _ = ask()
        _ = go(.brain(jobID: "job-1", .text("Let me check your calendar")))
        #expect(go(.brain(jobID: "job-1", .tool(name: "calendar"))) == [.say("Let me check your calendar")])
    }

    @Test mutating func aResultThatWasntStreamedIsStillSaid() {
        _ = ask()
        #expect(go(.brain(jobID: "job-1", .done(result: "It's **17:10**.", ok: true))) == [.say("It's 17:10.")])
        _ = ask("open mail")
    }

    @Test mutating func failuresAreSaidPlainly() {
        _ = ask()
        #expect(go(.brainFailed(jobID: "job-1", reason: "Claude Code isn't signed in.")) == [.say("Claude Code isn't signed in.")])
        #expect(c.jobs.first?.status == .failed)
    }

    @Test mutating func betweenSentencesHeKeepsThinkingNotListening() {
        _ = ask()
        _ = go(.brain(jobID: "job-1", .text("One moment. ")))
        #expect(go(.playbackDrained) == [])                       // the job is still working
        #expect(c.phase == .thinking)
        #expect(go(.brain(jobID: "job-1", .done(result: "", ok: true))) == [.freshEars])
        #expect(c.phase == .listening)
    }

    @Test mutating func aQuietSpellEndsTheConversation() {
        _ = ask()
        _ = go(.brain(jobID: "job-1", .done(result: "Nothing today.", ok: true)))
        _ = go(.playbackDrained)
        #expect(go(.tick, after: 3) == [])
        #expect(go(.tick, after: 6) == [.freshEars])
        #expect(c.phase == .standby)
    }

    @Test mutating func hisOwnVoiceAfterSpeakingIsIgnored() {
        _ = ask()
        _ = go(.brain(jobID: "job-1", .done(result: "Light rain from five, so take an umbrella.", ok: true)))
        _ = go(.playbackDrained)
        _ = go(.heard("take an umbrella"), after: 0.3)           // too soon, and his own words
        _ = go(.heard("so take an umbrella"), after: 1)          // his own words
        #expect(go(.tick, after: 2) == [])
        #expect(c.phase == .listening)
    }

    @Test mutating func onlyHisNameInterruptsHim() {
        _ = ask()
        _ = go(.brain(jobID: "job-1", .text("You have three meetings today. The first ")))
        #expect(go(.heard("you have three meetings")) == [])      // his own voice
        #expect(c.phase == .speaking)
        #expect(go(.heard("Jarvis stop")) == [.stopSpeaking])
        #expect(c.phase == .listening)
        // the rest of that job's words stay unsaid
        #expect(go(.brain(jobID: "job-1", .text("is at nine. "))) == [])
        // "stop" settles into nothing: back to waiting, the job cancelled
        #expect(go(.tick, after: 1.5) == [.cancelJob(id: "job-1"), .freshEars])
        #expect(c.phase == .standby)
    }

    @Test mutating func stopSilencesHimAndHeListens() {
        _ = ask()
        _ = go(.brain(jobID: "job-1", .text("A long answer. ")))
        #expect(go(.hush) == [.stopSpeaking, .freshEars])
        #expect(c.phase == .listening)
        #expect(go(.hush) == [])                                   // nothing to stop
    }

    @Test mutating func theShortcutOpensTheConversationWithoutHisName() {
        #expect(go(.summon) == [.freshEars])
        #expect(c.phase == .listening)
        _ = go(.heard("what time is it"))
        #expect(go(.tick, after: 1.5) == [.startJob(id: "job-1", request: "what time is it")])
        // pressed while he's speaking: he stops and listens
        _ = go(.brain(jobID: "job-1", .text("It's ten. ")))
        #expect(go(.summon) == [.stopSpeaking, .freshEars])
        #expect(c.phase == .listening)
        // pressed again: that's all
        #expect(go(.summon) == [.freshEars])
        #expect(c.phase == .standby)
    }

    @Test mutating func hisNameAloneWaitsThenGivesUp() {
        _ = go(.heard("Jarvis"))
        #expect(c.phase == .listening)
        #expect(go(.tick, after: 8) == [.freshEars])
        #expect(c.phase == .standby)
    }

    @Test mutating func typingWorksWithoutTheMicrophone() {
        #expect(go(.typed("  open mail ")) == [.startJob(id: "job-1", request: "open mail")])
        #expect(c.phase == .thinking)
    }

    @Test mutating func aTimerEndingIsSaidUnprompted() {
        #expect(go(.announce("The tea timer has finished.")) == [.say("The tea timer has finished.")])
        #expect(c.phase == .speaking)
        #expect(go(.playbackDrained) == [.freshEars])
        #expect(c.phase == .listening)                             // you can answer him
    }

    @Test mutating func muteSilencesEverythingAndHisNameIsIgnored() {
        _ = ask()
        _ = go(.brain(jobID: "job-1", .text("Hello there. ")))
        #expect(go(.mute(true)) == [.stopSpeaking])
        #expect(c.phase == .off)
        #expect(go(.heard("Jarvis hello")) == [])
        #expect(go(.announce("The timer has finished.")) == [])
        #expect(go(.mute(false)) == [.freshEars])
        #expect(c.phase == .standby)
    }

    @Test mutating func aNewRequestWhileWorkingSilencesTheOldAnswer() {
        _ = ask()
        #expect(go(.typed("actually, open mail")) == [.startJob(id: "job-2", request: "actually, open mail")])
        #expect(go(.brain(jobID: "job-1", .text("Two meetings today. "))) == [])
        #expect(go(.brain(jobID: "job-2", .text("Opening Mail. "))) == [.say("Opening Mail.")])
    }
}
