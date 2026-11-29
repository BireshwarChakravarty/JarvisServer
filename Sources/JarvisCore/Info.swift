import Foundation

/// Weather (Open-Meteo, free and keyless) and news (RSS): parsing and wording. The app does the fetching.
public enum Weather {
    public static func geocodeURL(_ place: String) -> URL {
        var c = URLComponents(string: "https://geocoding-api.open-meteo.com/v1/search")!
        c.queryItems = [.init(name: "name", value: place), .init(name: "count", value: "1"), .init(name: "language", value: "en")]
        return c.url!
    }

    public static func forecastURL(lat: Double, lon: Double) -> URL {
        var c = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
        c.queryItems = [
            .init(name: "latitude", value: String(format: "%.4f", lat)), .init(name: "longitude", value: String(format: "%.4f", lon)),
            .init(name: "current", value: "temperature_2m,apparent_temperature,relative_humidity_2m,weather_code,wind_speed_10m,is_day"),
            .init(name: "daily", value: "weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max,sunrise,sunset"),
            .init(name: "timezone", value: "auto"), .init(name: "forecast_days", value: "7"),
        ]
        return c.url!
    }

    public struct Place: Equatable, Sendable { public let name: String; public let lat: Double; public let lon: Double }

    public static func place(from data: Data) -> Place? {
        guard let r = JSON.parse(data)?["results"]?[0], let lat = r["latitude"]?.double, let lon = r["longitude"]?.double else { return nil }
        var name = r["name"]?.string ?? ""
        if let c = r["country"]?.string, !c.isEmpty { name += ", \(c)" }
        return Place(name: name, lat: lat, lon: lon)
    }

    public static func describe(code: Int) -> String {
        switch code {
        case 0: return "clear"
        case 1: return "mostly clear"
        case 2: return "partly cloudy"
        case 3: return "overcast"
        case 45, 48: return "foggy"
        case 51, 53, 55: return "drizzle"
        case 56, 57: return "freezing drizzle"
        case 61: return "light rain"
        case 63: return "rain"
        case 65: return "heavy rain"
        case 66, 67: return "freezing rain"
        case 71, 73, 75, 77: return "snow"
        case 80, 81: return "showers"
        case 82: return "heavy showers"
        case 85, 86: return "snow showers"
        case 95: return "thunderstorms"
        case 96, 99: return "thunderstorms with hail"
        default: return "mixed weather"
        }
    }

    /// A short report for the voice to speak in its own words.
    public static func report(from data: Data, place: String, when: String) -> String? {
        guard let j = JSON.parse(data), let cur = j["current"], let daily = j["daily"] else { return nil }
        func d(_ key: String, _ i: Int) -> Double? { daily[key]?[i]?.double }
        func r(_ x: Double?) -> String { x.map { String(Int($0.rounded())) } ?? "?" }
        let days = daily["time"]?.array?.count ?? 0
        switch when {
        case "tomorrow" where days > 1:
            return "Tomorrow in \(place): \(describe(code: Int(d("weather_code", 1) ?? -1))), high \(r(d("temperature_2m_max", 1)))°C, low \(r(d("temperature_2m_min", 1)))°C, \(r(d("precipitation_probability_max", 1)))% chance of rain."
        case "week" where days > 1:
            let names = daily["time"]?.array?.compactMap(\.string) ?? []
            var lines: [String] = []
            for i in 0..<min(days, 7) {
                lines.append("\(weekday(names[safe: i]) ?? "Day \(i + 1)"): \(describe(code: Int(d("weather_code", i) ?? -1))), \(r(d("temperature_2m_max", i)))/\(r(d("temperature_2m_min", i)))°C, rain \(r(d("precipitation_probability_max", i)))%")
            }
            return "This week in \(place): " + lines.joined(separator: "; ") + "."
        default:
            var s = "Now in \(place): \(describe(code: cur["weather_code"]?.int ?? -1)), \(r(cur["temperature_2m"]?.double))°C"
            if let f = cur["apparent_temperature"]?.double, let t = cur["temperature_2m"]?.double, abs(f - t) >= 2 { s += " (feels like \(r(f))°C)" }
            s += ", humidity \(r(cur["relative_humidity_2m"]?.double))%, wind \(r(cur["wind_speed_10m"]?.double)) km/h."
            s += " Today: high \(r(d("temperature_2m_max", 0)))°C, low \(r(d("temperature_2m_min", 0)))°C, \(r(d("precipitation_probability_max", 0)))% chance of rain."
            return s
        }
    }

    static func weekday(_ iso: String?) -> String? {
        guard let iso else { return nil }
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.locale = Locale(identifier: "en_US_POSIX")
        guard let date = f.date(from: iso) else { return nil }
        let w = DateFormatter(); w.dateFormat = "EEEE"; w.locale = Locale(identifier: "en_GB")
        return w.string(from: date)
    }
}

public enum News {
    public static func url(topic: String?, region: String = "IN") -> URL {
        let lang = "en-\(region)"
        if let topic, !topic.trimmingCharacters(in: .whitespaces).isEmpty {
            var c = URLComponents(string: "https://news.google.com/rss/search")!
            c.queryItems = [.init(name: "q", value: topic), .init(name: "hl", value: lang), .init(name: "gl", value: region), .init(name: "ceid", value: "\(region):en")]
            return c.url!
        }
        var c = URLComponents(string: "https://news.google.com/rss")!
        c.queryItems = [.init(name: "hl", value: lang), .init(name: "gl", value: region), .init(name: "ceid", value: "\(region):en")]
        return c.url!
    }

    /// Headline titles from an RSS feed (Google News appends " - Source"; kept, it's useful to say).
    public static func headlines(from xml: String, count: Int) -> [String] {
        var out: [String] = []
        var rest = Substring(xml)
        while out.count < count, let item = rest.range(of: "<item>") {
            rest = rest[item.upperBound...]
            guard let s = rest.range(of: "<title>"), let e = rest.range(of: "</title>"), s.upperBound <= e.lowerBound else { break }
            var t = String(rest[s.upperBound..<e.lowerBound])
            t = t.replacingOccurrences(of: "<![CDATA[", with: "").replacingOccurrences(of: "]]>", with: "")
            t = t.replacingOccurrences(of: "&amp;", with: "&").replacingOccurrences(of: "&quot;", with: "\"")
                .replacingOccurrences(of: "&#39;", with: "'").replacingOccurrences(of: "&apos;", with: "'")
                .replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">")
            t = t.trimmingCharacters(in: .whitespacesAndNewlines)
            if !t.isEmpty { out.append(t) }
            rest = rest[e.upperBound...]
        }
        return out
    }
}

extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}

public extension Weather {
    struct Compact: Equatable, Sendable {
        public let temperature: Int
        public let summary: String
        public let high: Int
        public let low: Int
        public let rainChance: Int
        public let isDay: Bool

        public init(temperature: Int, summary: String, high: Int, low: Int, rainChance: Int, isDay: Bool) {
            self.temperature = temperature; self.summary = summary; self.high = high
            self.low = low; self.rainChance = rainChance; self.isDay = isDay
        }
    }

    /// The few numbers the HUD's weather panel shows.
    static func compact(from data: Data) -> Compact? {
        guard let j = JSON.parse(data), let cur = j["current"], let t = cur["temperature_2m"]?.double else { return nil }
        let d = j["daily"]
        return Compact(temperature: Int(t.rounded()), summary: describe(code: cur["weather_code"]?.int ?? -1),
                       high: Int((d?["temperature_2m_max"]?[0]?.double ?? t).rounded()),
                       low: Int((d?["temperature_2m_min"]?[0]?.double ?? t).rounded()),
                       rainChance: d?["precipitation_probability_max"]?[0]?.int ?? 0,
                       isDay: (cur["is_day"]?.int ?? 1) == 1)
    }
}
