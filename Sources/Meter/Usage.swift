import Foundation

enum Provider: String, CaseIterable, Identifiable, Codable {
    case claude = "Claude"
    case chatGPT = "ChatGPT"

    var id: Self { self }
    var cli: String { self == .claude ? "claude" : "codex" }
    var clientName: String { self == .claude ? "Claude Code" : "Codex" }
}

struct Account: Equatable {
    let email: String?
    let plan: String?

    init(email: String?, plan: String?) {
        self.email = email
        self.plan = plan.flatMap {
            guard !$0.isEmpty && $0 != "unknown" else { return nil }
            return $0.replacingOccurrences(of: "_", with: " ").capitalized
        }
    }
}

struct Limit: Identifiable, Equatable {
    enum Period: String {
        case session = "Session"
        case weekly = "Weekly"
    }

    var id: Period { period }
    let period: Period
    let remaining: Int
    let reset: Date?

    init(_ period: Period, remaining: Int, reset: Date? = nil) {
        self.period = period
        self.remaining = min(100, max(0, remaining))
        self.reset = reset
    }

    func countdown(at date: Date) -> String {
        guard let reset else { return "—" }
        let minutes = Int(ceil(reset.timeIntervalSince(date) / 60))
        if minutes <= 0 { return "Now" }
        if minutes < 60 { return "\(minutes)m" }
        if minutes < 1440 { return "\(minutes / 60)h \(minutes % 60)m" }
        return "\(minutes / 1440)d \(minutes / 60 % 24)h"
    }
}

enum ClientError: LocalizedError, Equatable {
    case missing(Provider), signedOut, unavailable, timedOut, login, setup, browser, storage

    var errorDescription: String? {
        switch self {
        case .missing(let provider): "Install \(provider.clientName) to connect."
        case .signedOut: "Sign in again to refresh usage."
        case .unavailable: "Couldn’t read usage. Try again later."
        case .timedOut: "The request timed out. Try again."
        case .login: "Sign-in didn’t finish. Try connecting again."
        case .setup: "Finish Claude Code setup, then refresh."
        case .browser: "Couldn’t open the sign-in page."
        case .storage: "Couldn’t open Meter’s local profile."
        }
    }
}

struct CodexLimits: Decodable {
    struct Window: Decodable {
        let usedPercent: Double
        let resetsAt: Double?
        let windowDurationMins: Int?
    }

    struct Snapshot: Decodable {
        let primary: Window?
        let secondary: Window?
    }

    let rateLimits: Snapshot?
    let rateLimitsByLimitId: [String: Snapshot]?

    func limits() throws -> [Limit] {
        let quota = rateLimitsByLimitId?["codex"] ?? rateLimits
        var values: [Limit.Period: Limit] = [:]
        for (index, window) in [quota?.primary, quota?.secondary].enumerated() {
            guard let window else { continue }
            let period: Limit.Period
            switch window.windowDurationMins {
            case 300: period = .session
            case 10080: period = .weekly
            case nil: period = index == 0 ? .session : .weekly
            default: continue
            }
            let used = min(100, max(0, window.usedPercent))
            values[period] = Limit(period, remaining: Int((100 - used).rounded()),
                                   reset: window.resetsAt.map(Date.init(timeIntervalSince1970:)))
        }
        let rows = [values[.session], values[.weekly]].compactMap(\.self)
        guard !rows.isEmpty else { throw ClientError.unavailable }
        return rows
    }
}

enum ClaudePanel {
    static func plain(_ data: Data) -> String {
        String(decoding: data, as: UTF8.self)
            .replacingOccurrences(of: #"\x1B\][^\x07\x1B]*(?:\x07|\x1B\\)"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\x1B\[[0-9;?]*m"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\x1B\[[0-9;?<>]*[a-zA-Z~]"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
    }

    static func limits(_ text: String, now: Date = .now) -> [Limit] {
        let content = text.lowercased()
        let headers = content.matches(of: /current\s*(session|week(?:ly)?\s*(?:\([^)]*\))?)|extra\s*usage|what.s\s*contributing/)
        var rows: [Limit.Period: Limit] = [:]
        for (index, match) in headers.enumerated() {
            guard let name = match.output.1 else { continue }
            let key = name.filter(\.isLetter)
            let period: Limit.Period
            switch key {
            case "session": period = .session
            case "week", "weekly", "weekallmodels", "weeklyallmodels": period = .weekly
            default: continue
            }
            let end = index + 1 < headers.count ? headers[index + 1].range.lowerBound : content.endIndex
            let body = content[match.range.upperBound..<end].prefix(450)
            guard let percent = body.firstMatch(of: /(\d{1,3})\s*%\s*(used|left|remaining|consumed)/),
                  let number = Int(percent.output.1), number <= 100 else { continue }
            let remaining = ["used", "consumed"].contains(percent.output.2) ? 100 - number : number
            let reset = resetDate(String(body), now: now)
            rows[period] = Limit(period, remaining: remaining, reset: reset)
        }
        return [rows[.session], rows[.weekly]].compactMap(\.self)
    }

    static func resetDate(_ text: String, now: Date) -> Date? {
        if let delta = text.firstMatch(of: /resets?\s*in\s*(?:(\d{1,3})\s*d[a-z]*\s*)?(?:(\d{1,3})\s*h[a-z]*\s*)?(?:(\d{1,4})\s*m[a-z]*)?/) {
            let d = Int(delta.output.1 ?? "") ?? 0
            let h = Int(delta.output.2 ?? "") ?? 0
            let m = Int(delta.output.3 ?? "") ?? 0
            if (1...10080).contains(d * 1440 + h * 60 + m) {
                return now.addingTimeInterval(Double(d * 1440 + h * 60 + m) * 60)
            }
        }
        guard let match = text.firstMatch(of: /resets?\s*(?:on\s*)?(?:([a-z]{3,9})\s*(?:(\d{1,2})\s*,\s*)?\s*)?(?:at\s*)?(\d{1,2})(?::(\d{2}))?\s*(am|pm)?/) else { return nil }
        let (_, word, day, hour, minute, ampm) = match.output
        guard var h = Int(hour), h <= 23 else { return nil }
        if let ampm { h = h % 12 + (ampm == "pm" ? 12 : 0) }
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "en_US_POSIX")
        var parts = DateComponents(hour: h, minute: Int(minute ?? "0"), second: 0)
        if let word, word != "at" {
            let prefix = word.prefix(3).capitalized
            if let weekday = calendar.shortWeekdaySymbols.firstIndex(of: prefix) {
                parts.weekday = weekday + 1
            } else if let month = calendar.shortMonthSymbols.firstIndex(of: prefix), let day {
                parts.month = month + 1
                parts.day = Int(day)
            } else { return nil }
        }
        return calendar.nextDate(after: now, matching: parts, matchingPolicy: .nextTime)
    }
}
