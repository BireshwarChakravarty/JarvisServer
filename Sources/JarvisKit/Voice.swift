import Foundation

/// His voice is a plugin: anything that can hold a live spoken conversation and call tools.
/// The conversation's rules speak this vocabulary; each provider (Gemini Live today) translates it
/// to and from its own wire format. Adding another voice means writing one adapter.
public enum VoiceCommand: Equatable, Sendable {
    /// Something typed instead of said.
    case text(String)
    /// The microphone paused (muted, or the conversation ended).
    case audioStreamEnd
    /// A tool's result, and when it should be spoken.
    case toolResult(id: String, name: String, result: JSONValue, scheduling: Live.Scheduling?)
}

/// What a voice reports back. (Live.Event is already provider-neutral: audio, words heard and said,
/// interruptions, turns, tool calls, session handles.)
public typealias VoiceEvent = Live.Event

/// A voice provider's wire format.
public protocol VoiceWire: Sendable {
    /// The first message on a connection.
    func setup(_ s: Live.Setup) throws -> String
    /// Microphone audio, 16-bit PCM at 16 kHz.
    func audio(_ pcm16: Data) throws -> String
    func encode(_ c: VoiceCommand) throws -> String
    /// One message from the provider, as events.
    func events(from text: String) throws -> [VoiceEvent]
}

/// Gemini Live (`gemini-4-live`).
public struct GeminiWire: VoiceWire {
    public init() {}
    public func setup(_ s: Live.Setup) throws -> String { try s.message() }
    public func audio(_ pcm16: Data) throws -> String { try Live.audio(pcm16) }
    public func encode(_ c: VoiceCommand) throws -> String {
        switch c {
        case .text(let t): return try Live.text(t)
        case .audioStreamEnd: return try Live.audioStreamEnd()
        case .toolResult(let id, let name, let result, let scheduling):
            return try Live.toolResponse(id: id, name: name, result: result, scheduling: scheduling)
        }
    }
    public func events(from text: String) throws -> [VoiceEvent] { try Live.events(from: text) }
}
