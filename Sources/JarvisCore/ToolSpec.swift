import Foundation

/// One thing JARVIS can do. The same list is offered to Gemini Live (as function declarations) and
/// to the Claude Code brain (as MCP tools), and carried out by the Mac app's ToolKit.
public struct ToolSpec: Sendable {
    public enum Audience: Sendable { case both, voiceOnly, brainOnly }

    public let name: String
    public let description: String
    /// JSON Schema (lower-case types) of the arguments: {"type":"object","properties":…,"required":[…]}.
    public let parameters: JSON
    /// Changes something that's hard to undo or speaks for the user (sending a message, quitting an app):
    /// done only after the user says yes.
    public let risky: Bool
    public let audience: Audience
    /// For Gemini Live: let the conversation carry on while this runs (the brain can take a while).
    public let nonBlocking: Bool

    public init(_ name: String, _ description: String, params: [String: JSON] = [:], required: [String] = [],
                risky: Bool = false, audience: Audience = .both, nonBlocking: Bool = false) {
        self.name = name
        self.description = description
        var props = params
        var req = required
        if risky {
            props["confirmed"] = .object(["type": "boolean",
                                          "description": "true only after the user has clearly said yes to exactly this action in this conversation"])
            if !req.contains("confirmed") { req.append("confirmed") }
        }
        var schema: [String: JSON] = ["type": "object", "properties": .object(props)]
        if !req.isEmpty { schema["required"] = .array(req.map { .string($0) }) }
        self.parameters = .object(schema)
        self.risky = risky
        self.audience = audience
        self.nonBlocking = nonBlocking
    }

    /// The MCP tool listing entry.
    public var mcp: JSON {
        var schema = parameters
        if risky, case .object(var o) = schema {
            // the brain can't hear the user; the app asks them itself, so the brain needn't pass "confirmed"
            if case .object(var p) = o["properties"] ?? .null { p["confirmed"] = nil; o["properties"] = .object(p) }
            if case .array(let r) = o["required"] ?? .null {
                let rest = r.filter { $0 != .string("confirmed") }
                o["required"] = rest.isEmpty ? nil : .array(rest)
            }
            schema = .object(o)
        }
        return ["name": .string(name), "description": .string(description), "inputSchema": schema]
    }

    /// The Gemini function declaration (OpenAPI schema with upper-case type names).
    public var gemini: JSON {
        var d: [String: JSON] = ["name": .string(name), "description": .string(description)]
        if case .object(let o) = parameters, case .object(let p) = o["properties"] ?? .null, !p.isEmpty {
            d["parameters"] = ToolSpec.openAPI(parameters)
        }
        if nonBlocking { d["behavior"] = "NON_BLOCKING" }
        return .object(d)
    }

    static func openAPI(_ s: JSON) -> JSON {
        switch s {
        case .object(var o):
            if case .string(let t) = o["type"] ?? .null { o["type"] = .string(t.uppercased()) }
            if case .object(let p) = o["properties"] ?? .null { o["properties"] = .object(p.mapValues(openAPI)) }
            if let items = o["items"] { o["items"] = openAPI(items) }
            return .object(o)
        default: return s
        }
    }
}

private func str(_ d: String) -> JSON { ["type": "string", "description": .string(d)] }
private func int(_ d: String) -> JSON { ["type": "integer", "description": .string(d)] }
private func bool(_ d: String) -> JSON { ["type": "boolean", "description": .string(d)] }
private func choice(_ d: String, _ values: [String]) -> JSON {
    ["type": "string", "description": .string(d), "enum": .array(values.map { .string($0) })]
}

public enum Tools {
    public static let all: [ToolSpec] = [
        ToolSpec("get_time", "The current local date and time on this Mac."),

        // timers and alarms
        ToolSpec("set_timer", "Start a countdown timer that rings and speaks when done.",
                 params: ["seconds": int("Length in seconds"), "label": str("Optional name, e.g. 'pasta'")], required: ["seconds"]),
        ToolSpec("set_alarm", "Set an alarm for a clock time today or tomorrow (24-hour, e.g. '06:30').",
                 params: ["time": str("HH:mm, 24-hour"), "label": str("Optional name")], required: ["time"]),
        ToolSpec("list_timers", "Timers and alarms that are running, with time left."),
        ToolSpec("cancel_timer", "Cancel a timer or alarm by its label, or all of them.",
                 params: ["label": str("Label to cancel; omit or 'all' to cancel every one")]),

        // information
        ToolSpec("get_weather", "Weather now and forecast. Uses the user's home city unless a place is given.",
                 params: ["place": str("City or place; omit for home"), "when": choice("Which forecast", ["now", "today", "tomorrow", "week"])]),
        ToolSpec("get_news", "Latest headlines, optionally on a topic.",
                 params: ["topic": str("Topic or keyword; omit for top stories"), "count": int("How many headlines, default 5")]),

        // calendar and reminders
        ToolSpec("calendar_events", "Events in the user's calendars.",
                 params: ["day": str("'today', 'tomorrow', a weekday name, or YYYY-MM-DD; default today"),
                          "days": int("Number of days from that day, default 1")]),
        ToolSpec("calendar_add", "Add an event to the user's default calendar.",
                 params: ["title": str("Event title"), "start": str("Local start, YYYY-MM-DDTHH:mm"),
                          "minutes": int("Length in minutes, default 60"), "location": str("Optional location")],
                 required: ["title", "start"]),
        ToolSpec("reminders_list", "Incomplete reminders, optionally from one list.",
                 params: ["list": str("Reminders list name; omit for all")]),
        ToolSpec("reminders_add", "Add a reminder, optionally with a due time.",
                 params: ["title": str("What to remember"), "due": str("Optional local due time YYYY-MM-DDTHH:mm"),
                          "list": str("Optional list name")], required: ["title"]),
        ToolSpec("reminders_done", "Mark a reminder complete by (part of) its title.",
                 params: ["title": str("Title or part of it")], required: ["title"]),

        // messages
        ToolSpec("messages_send", "Send an iMessage or SMS through the Messages app. Read the message back to the user and get a yes first.",
                 params: ["to": str("Contact name, phone number or email"), "text": str("The message")],
                 required: ["to", "text"], risky: true),
        ToolSpec("messages_read", "Recent incoming iMessages and texts from the Messages app (needs Full Disk Access).",
                 params: ["from": str("Optional contact name or number"), "count": int("How many, default 5"),
                          "unread": bool("Only unread messages")]),

        // WhatsApp (the WhatsApp Mac app)
        ToolSpec("whatsapp_read", "Recent incoming WhatsApp messages from the WhatsApp Mac app.",
                 params: ["from": str("Optional contact or group name"), "count": int("How many, default 5"),
                          "unread": bool("Only chats with unread messages")]),
        ToolSpec("whatsapp_send", "Send a WhatsApp message to a contact through the WhatsApp Mac app. Read it back and get a yes first.",
                 params: ["to": str("Contact name or phone number"), "text": str("The message")], required: ["to", "text"], risky: true),

        // email (Gmail or Mailspring, chosen in Settings)
        ToolSpec("email_list", "The user's email: unread in the inbox by default, or matching a search.",
                 params: ["query": str("Optional search, e.g. 'from:priya' or 'invoice'"), "unread": bool("Only unread, default true when no query"),
                          "count": int("How many, default 5")]),
        ToolSpec("email_read", "The full text of one email, by the id from email_list.",
                 params: ["id": str("Email id")], required: ["id"]),
        ToolSpec("email_send", "Send a new email. Read the recipient, subject and message back and get a yes first.",
                 params: ["to": str("Email address or contact name"), "subject": str("Subject"), "body": str("The message")],
                 required: ["to", "subject", "body"], risky: true),
        ToolSpec("email_reply", "Reply to an email, by the id from email_list. Read the reply back and get a yes first.",
                 params: ["id": str("Email id"), "body": str("The reply")], required: ["id", "body"], risky: true),

        // music and sound
        ToolSpec("music", "Control the Music app (or Spotify if it is playing).",
                 params: ["action": choice("What to do", ["play", "pause", "next", "previous", "now_playing", "play_query", "shuffle_on", "shuffle_off"]),
                          "query": str("For play_query: a song, artist, album or playlist name")], required: ["action"]),
        ToolSpec("volume", "Set or change the Mac's output volume.",
                 params: ["level": int("0 to 100"), "change": choice("Relative change", ["up", "down", "mute", "unmute"])]),

        // the Mac
        ToolSpec("open_app", "Open (or bring forward) an app by name.", params: ["name": str("App name")], required: ["name"]),
        ToolSpec("quit_app", "Quit an app by name. Unsaved work may be lost, so ask first.",
                 params: ["name": str("App name")], required: ["name"], risky: true),
        ToolSpec("open_url", "Open a web address, or search the web if given words.",
                 params: ["url": str("A URL, or words to search for")], required: ["url"]),
        ToolSpec("mac", "Everyday Mac actions and status.",
                 params: ["action": choice("Action", ["lock", "sleep_display", "dark_mode_on", "dark_mode_off", "screenshot",
                                                      "battery", "status"])],
                 required: ["action"]),
        ToolSpec("run_shortcut", "Run one of the user's Shortcuts by name.",
                 params: ["name": str("Shortcut name"), "input": str("Optional text input")], required: ["name"]),

        ToolSpec("briefing", "The morning briefing: weather, today's calendar and reminders, what's unread, and the headlines."),

        // the screen and other apps ("read my screen", "do it for me")
        ToolSpec("read_screen", "Read what's on the screen: the front window's text (or the whole screen). For the brain, a screenshot file is saved too.",
                 params: ["whole_screen": bool("The whole screen rather than the front window")]),
        ToolSpec("read_document", "Read a whole document, not just what's on screen: the file behind the front window (Preview, Pages, Word, TextEdit…) or a file you name. PDFs (scans too), Word, RTF, text, Pages/Numbers/Keynote, images.",
                 params: ["path": str("Optional: a file path instead of the front window's document")], audience: .brainOnly),
        ToolSpec("ui_look", "List the controls in an app's front window (buttons, fields, menus' targets), numbered #1, #2… Always look before acting.",
                 params: ["app": str("App name; omit for the frontmost app")], audience: .brainOnly),
        ToolSpec("ui_click", "Press a control by its number from ui_look (\"#12\") or its label. Buttons like Delete, Send or Buy are confirmed with the user first.",
                 params: ["target": str("\"#12\" or the control's label")], required: ["target"], audience: .brainOnly),
        ToolSpec("ui_type", "Type text, into a control if given (by number or label), else where the cursor is. Never into password fields.",
                 params: ["text": str("What to type"), "target": str("Optional control: \"#5\" or its label")], required: ["text"], audience: .brainOnly),
        ToolSpec("ui_key", "Press a key or shortcut, e.g. \"return\", \"cmd+s\", \"cmd+shift+t\", \"escape\".",
                 params: ["keys": str("The key combination")], required: ["keys"], audience: .brainOnly),
        ToolSpec("ui_menu", "Choose a menu item in an app's menu bar, e.g. \"File > Export…\".",
                 params: ["path": str("Menu path separated by >"), "app": str("Optional app name")], required: ["path"], audience: .brainOnly),

        // the home, through the user's Shortcuts (Home scenes and accessories)
        ToolSpec("home", "Control the home: lights, scenes, locks, AC, blinds. Runs the user's matching home shortcut (e.g. \"Living Room Lights Off\", \"Good Night\"). Use list=true to see what's available.",
                 params: ["request": str("What to do, in the user's words"), "list": bool("List the home shortcuts instead")]),

        // memory
        ToolSpec("remember", "Remember a fact about the user for the future (preferences, people, routines).",
                 params: ["fact": str("The fact, in a short sentence")], required: ["fact"]),
        ToolSpec("recall", "Look up what JARVIS remembers, optionally about a topic.",
                 params: ["about": str("Optional topic")]),
        ToolSpec("forget", "Forget remembered facts matching some words.",
                 params: ["about": str("Words that match the facts to forget")], required: ["about"]),

        // conversation plumbing (voice only)
        ToolSpec("ask_brain", "Hand a request to JARVIS's deeper brain (Claude) for anything that needs research, several steps, files, the web, coding, writing, or tools not listed here. Tell the user briefly that you're on it; the answer arrives later.",
                 params: ["request": str("The user's request in full, with any context they gave")], required: ["request"],
                 audience: .voiceOnly, nonBlocking: true),
        ToolSpec("answer_confirmation", "Pass on the user's yes or no when JARVIS's brain asked you to check with them.",
                 params: ["approved": bool("true if the user said yes")], required: ["approved"], audience: .voiceOnly),
        ToolSpec("approve", "Asks the user, out loud, whether the brain may use a tool that needs permission.",
                 params: ["tool_name": str("Tool that needs permission"), "input": ["type": "object", "description": "The tool's input"]],
                 required: ["tool_name"], audience: .brainOnly),
        ToolSpec("end_conversation", "The user is done (said goodbye, that's all, thanks that's it). Say a brief farewell first.",
                 audience: .voiceOnly),
    ]

    public static var forVoice: [ToolSpec] { all.filter { $0.audience != .brainOnly } }
    public static var forBrain: [ToolSpec] { all.filter { $0.audience != .voiceOnly } }

    public static func named(_ name: String) -> ToolSpec? { all.first { $0.name == name } }
}
