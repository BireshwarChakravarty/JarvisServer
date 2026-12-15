import Foundation

/// JARVIS's hands: the tools the brain (Claude Code) can use on this Mac. The catalogue and the
/// pure parts (dates, weather words, AppleScript quoting, key names) live here so they can be
/// tested; the app carries them out.
public enum Hands {
    static func s(_ d: String) -> JSONValue { ["type": "string", "description": .string(d)] }
    static func n(_ d: String) -> JSONValue { ["type": "number", "description": .string(d)] }
    static let when = "Local time on this Mac as yyyy-MM-dd'T'HH:mm (24-hour), e.g. 2026-03-14T15:30, or yyyy-MM-dd for a whole day."

    public static let tools: [MCP.Tool] = [
        MCP.Tool("now", "The exact date, time and time zone on this Mac."),
        MCP.Tool("calendar_events", "Events in the user's calendars between two times (default: the rest of today and tomorrow).",
                 ["from": s(when), "to": s(when)]),
        MCP.Tool("calendar_add", "Add an event to the user's default calendar.",
                 ["title": s("What it is."), "start": s(when), "end": s(when + " Default: an hour after start."),
                  "location": s("Where, if known."), "notes": s("Anything else.")], required: ["title", "start"]),
        MCP.Tool("reminders", "The user's open reminders, with due times."),
        MCP.Tool("reminder_add", "Add a reminder.", ["title": s("What to remember."), "due": s(when)], required: ["title"]),
        MCP.Tool("reminder_done", "Mark the open reminder whose title best matches as done.",
                 ["title": s("Its title, or a distinctive part of it.")], required: ["title"]),
        MCP.Tool("timer_start", "Start a timer. When it ends JARVIS tells the user out loud.",
                 ["minutes": n("How long, in minutes (decimals allowed)."), "label": s("What it's for, e.g. tea.")], required: ["minutes"]),
        MCP.Tool("timers", "Running timers and how long each has left."),
        MCP.Tool("timer_cancel", "Cancel a running timer.", ["label": s("Its label; leave out to cancel the only one.")]),
        MCP.Tool("weather", "Current weather and the forecast for today and tomorrow.",
                 ["place": s("A city or town. Leave out for the user's own city.")]),
        MCP.Tool("music", "Control the Music app: play, pause, next, previous, now_playing, or play something by name.",
                 ["action": ["type": "string", "enum": ["play", "pause", "next", "previous", "now_playing", "search_and_play"]],
                  "query": s("For search_and_play: a song, artist, album or playlist name.")], required: ["action"]),
        MCP.Tool("volume", "Set the Mac's output volume, or mute or unmute it.",
                 ["level": n("0 to 100."), "mute": ["type": "boolean"]]),
        MCP.Tool("open", "Open an app by name, a website, or a file or folder path.",
                 ["target": s("e.g. Safari, https://example.com, ~/Documents/plan.pdf")], required: ["target"]),
        MCP.Tool("contacts", "Look someone up in the user's contacts: phone numbers and email addresses.",
                 ["name": s("Their name, or part of it.")], required: ["name"]),
        MCP.Tool("send_message", "Send an iMessage or text. Only when the user has confirmed the exact words and the person. The user gets a few seconds to cancel.",
                 ["to": s("A phone number or email address (look names up with contacts first)."), "text": s("The exact message.")],
                 required: ["to", "text"], confirm: true),
        MCP.Tool("send_mail", "Send an email from the Mail app. Only when the user has confirmed it. The user gets a few seconds to cancel.",
                 ["to": s("Email address (look names up with contacts first)."), "subject": s("Subject line."), "body": s("The message.")],
                 required: ["to", "subject", "body"], confirm: true),
        MCP.Tool("find_files", "Find files on this Mac by name, or by what's in them.",
                 ["query": s("Words to look for."), "by": ["type": "string", "enum": ["name", "content"]]], required: ["query"]),
        MCP.Tool("screenshot", "See what's on the user's screen right now."),
        MCP.Tool("ui_look", "List the controls in the front window of an app (buttons, fields, menus…), numbered, so they can be pressed or typed into.",
                 ["app": s("The app's name. Leave out for the app in front.")]),
        MCP.Tool("ui_press", "Press a control by its number from the last ui_look.", ["number": n("The control's number.")], required: ["number"]),
        MCP.Tool("ui_type", "Type text into a field by its number from the last ui_look, or into whatever has focus. Never for passwords.",
                 ["number": n("The field's number; leave out for the focused field."), "text": s("What to type.")], required: ["text"]),
        MCP.Tool("ui_keys", "Press a key or shortcut in the app in front, e.g. return, escape, tab, cmd+s, cmd+shift+n.",
                 ["keys": s("The key combination.")], required: ["keys"]),
    ]

    public static func tool(_ name: String) -> MCP.Tool? { tools.first { $0.name == name } }

    // MARK: Dates

    /// Reads a time the brain wrote: local wall-clock ("2026-03-14T15:30", with or without seconds,
    /// "2026-03-14 15:30"), a whole day ("2026-03-14"), or ISO 8601 with a zone.
    public static func date(_ s: String, in tz: TimeZone) -> (date: Date, allDay: Bool)? {
        let t = s.trimmingCharacters(in: .whitespaces)
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime]
        if let d = iso.date(from: t) { return (d, false) }
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = iso.date(from: t) { return (d, false) }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = tz
        for fmt in ["yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd'T'HH:mm", "yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd HH:mm"] {
            f.dateFormat = fmt
            if let d = f.date(from: t) { return (d, false) }
        }
        f.dateFormat = "yyyy-MM-dd"
        if let d = f.date(from: t) { return (d, true) }
        return nil
    }

    /// "Tue 14 Mar 15:30", on the 24-hour clock.
    public static func spoken(_ d: Date, in tz: TimeZone, withDay: Bool = true) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_GB")
        f.timeZone = tz
        f.dateFormat = withDay ? "EEE d MMM HH:mm" : "HH:mm"
        return f.string(from: d)
    }

    public static func day(_ d: Date, in tz: TimeZone) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_GB")
        f.timeZone = tz
        f.dateFormat = "EEE d MMM"
        return f.string(from: d)
    }

    /// "4 min 30 s", "1 h 5 min".
    public static func duration(_ seconds: Double) -> String {
        let s = Int(seconds.rounded())
        if s >= 3600 { return "\(s / 3600) h \((s % 3600) / 60) min" }
        if s >= 60 { return s % 60 == 0 ? "\(s / 60) min" : "\(s / 60) min \(s % 60) s" }
        return "\(s) s"
    }

    // MARK: Weather (Open-Meteo: free, no key)

    public static func geocodeURL(_ place: String) -> URL? {
        var c = URLComponents(string: "https://geocoding-api.open-meteo.com/v1/search")
        c?.queryItems = [.init(name: "name", value: place), .init(name: "count", value: "1"),
                         .init(name: "language", value: "en"), .init(name: "format", value: "json")]
        return c?.url
    }

    public static func forecastURL(latitude: Double, longitude: Double) -> URL? {
        var c = URLComponents(string: "https://api.open-meteo.com/v1/forecast")
        c?.queryItems = [
            .init(name: "latitude", value: String(latitude)), .init(name: "longitude", value: String(longitude)),
            .init(name: "current", value: "temperature_2m,apparent_temperature,relative_humidity_2m,weather_code,wind_speed_10m"),
            .init(name: "daily", value: "weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max,sunrise,sunset"),
            .init(name: "timezone", value: "auto"), .init(name: "forecast_days", value: "2"),
        ]
        return c?.url
    }

    /// The first place a geocoding answer names: (name, latitude, longitude).
    public static func place(from json: JSONValue) -> (name: String, latitude: Double, longitude: Double)? {
        guard case .array(let rs)? = json["results"], let r = rs.first,
              let lat = r["latitude"]?.number, let lon = r["longitude"]?.number, let name = r["name"]?.string else { return nil }
        let rest = [r["admin1"]?.string, r["country"]?.string].compactMap { $0 }.filter { $0 != name }
        return (([name] + rest).joined(separator: ", "), lat, lon)
    }

    /// A forecast answer, in words the brain can turn into a sentence.
    public static func weatherReport(_ json: JSONValue, place: String) -> String? {
        guard let cur = json["current"], let temp = cur["temperature_2m"]?.number else { return nil }
        var lines = ["\(place), now: \(words(Int(cur["weather_code"]?.number ?? -1))), \(Int(temp.rounded()))°C"
            + (cur["apparent_temperature"]?.number.map { " (feels like \(Int($0.rounded()))°C)" } ?? "")
            + (cur["wind_speed_10m"]?.number.map { ", wind \(Int($0.rounded())) km/h" } ?? "")
            + (cur["relative_humidity_2m"]?.number.map { ", humidity \(Int($0))%" } ?? "") + "."]
        if let d = json["daily"] {
            for (i, label) in ["Today", "Tomorrow"].enumerated() {
                func v(_ k: String) -> JSONValue? { if case .array(let a)? = d[k], i < a.count { return a[i] }; return nil }
                guard let hi = v("temperature_2m_max")?.number, let lo = v("temperature_2m_min")?.number else { continue }
                var l = "\(label): \(words(Int(v("weather_code")?.number ?? -1))), \(Int(lo.rounded()))–\(Int(hi.rounded()))°C"
                if let p = v("precipitation_probability_max")?.number { l += ", \(Int(p))% chance of rain" }
                if i == 0, let rise = v("sunrise")?.string, let set = v("sunset")?.string {
                    l += ", sunrise \(rise.suffix(5)), sunset \(set.suffix(5))"
                }
                lines.append(l + ".")
            }
        }
        return lines.joined(separator: " ")
    }

    /// WMO weather codes in words.
    public static func words(_ code: Int) -> String {
        switch code {
        case 0: return "clear"
        case 1: return "mostly clear"
        case 2: return "partly cloudy"
        case 3: return "overcast"
        case 45, 48: return "fog"
        case 51, 53, 55: return "drizzle"
        case 56, 57: return "freezing drizzle"
        case 61: return "light rain"
        case 63: return "rain"
        case 65: return "heavy rain"
        case 66, 67: return "freezing rain"
        case 71: return "light snow"
        case 73: return "snow"
        case 75: return "heavy snow"
        case 77: return "snow grains"
        case 80, 81: return "showers"
        case 82: return "violent showers"
        case 85, 86: return "snow showers"
        case 95: return "thunderstorms"
        case 96, 99: return "thunderstorms with hail"
        default: return "unknown conditions"
        }
    }

    // MARK: AppleScript

    /// A Swift string as an AppleScript string literal.
    public static func quoted(_ s: String) -> String {
        "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    public static func musicScript(action: String, query: String?) -> String? {
        switch action {
        case "play": return "tell application \"Music\" to play"
        case "pause": return "tell application \"Music\" to pause"
        case "next": return "tell application \"Music\" to next track"
        case "previous": return "tell application \"Music\" to previous track"
        case "now_playing":
            return """
            tell application "Music"
                if player state is playing then
                    return (name of current track) & " by " & (artist of current track)
                else
                    return "Nothing is playing."
                end if
            end tell
            """
        case "search_and_play":
            guard let q = query?.trimmingCharacters(in: .whitespaces), !q.isEmpty else { return nil }
            let lit = quoted(q)
            return """
            tell application "Music"
                try
                    play user playlist \(lit)
                    return "Playing the playlist " & \(lit) & "."
                end try
                set found to (every track of library playlist 1 whose name contains \(lit) or artist contains \(lit) or album contains \(lit))
                if (count of found) is 0 then return "Nothing in the library matches " & \(lit) & "."
                play item 1 of found
                return "Playing " & (name of current track) & " by " & (artist of current track) & "."
            end tell
            """
        default: return nil
        }
    }

    public static func messageScript(to: String, text: String) -> String {
        """
        tell application "Messages"
            set svc to 1st account whose service type = iMessage
            send \(quoted(text)) to participant \(quoted(to)) of svc
        end tell
        """
    }

    public static func mailScript(to: String, subject: String, body: String) -> String {
        """
        tell application "Mail"
            set m to make new outgoing message with properties {subject:\(quoted(subject)), content:\(quoted(body)), visible:false}
            tell m to make new to recipient at end of to recipients with properties {address:\(quoted(to))}
            send m
        end tell
        """
    }

    // MARK: Keys

    /// A shortcut like "cmd+shift+s" as macOS virtual key code and modifier names; nil if unknown.
    public static func keys(_ combo: String) -> (code: UInt16, modifiers: Set<String>)? {
        let parts = combo.lowercased().replacingOccurrences(of: " ", with: "").split(separator: "+").map(String.init)
        guard let key = parts.last, !key.isEmpty else { return nil }
        var mods = Set<String>()
        for p in parts.dropLast() {
            switch p {
            case "cmd", "command", "⌘": mods.insert("cmd")
            case "shift", "⇧": mods.insert("shift")
            case "alt", "option", "opt", "⌥": mods.insert("option")
            case "ctrl", "control", "⌃": mods.insert("control")
            default: return nil
            }
        }
        guard let code = keyCodes[key] else { return nil }
        return (code, mods)
    }

    static let keyCodes: [String: UInt16] = [
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11, "q": 12,
        "w": 13, "e": 14, "r": 15, "y": 16, "t": 17, "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23,
        "=": 24, "9": 25, "7": 26, "-": 27, "8": 28, "0": 29, "]": 30, "o": 31, "u": 32, "[": 33, "i": 34,
        "p": 35, "l": 37, "j": 38, "'": 39, "k": 40, ";": 41, "\\": 42, ",": 43, "/": 44, "n": 45, "m": 46,
        ".": 47, "`": 50,
        "return": 36, "enter": 36, "tab": 48, "space": 49, "delete": 51, "backspace": 51, "escape": 53, "esc": 53,
        "forwarddelete": 117, "home": 115, "end": 119, "pageup": 116, "pagedown": 121,
        "left": 123, "right": 124, "down": 125, "up": 126,
        "f1": 122, "f2": 120, "f3": 99, "f4": 118, "f5": 96, "f6": 97, "f7": 98, "f8": 100, "f9": 101,
        "f10": 109, "f11": 103, "f12": 111,
    ]

    /// What a control is, from its accessibility role, in plain words; nil for roles not worth listing.
    public static func kind(role: String) -> String? {
        switch role {
        case "AXButton": return "button"
        case "AXTextField", "AXComboBox", "AXSearchField": return "field"
        case "AXTextArea": return "text area"
        case "AXCheckBox": return "checkbox"
        case "AXRadioButton": return "option"
        case "AXPopUpButton", "AXMenuButton": return "menu"
        case "AXLink": return "link"
        case "AXTab", "AXTabButton": return "tab"
        case "AXSlider": return "slider"
        case "AXMenuItem": return "menu item"
        case "AXDisclosureTriangle": return "disclosure"
        case "AXCell", "AXRow": return "row"
        default: return nil
        }
    }
}
