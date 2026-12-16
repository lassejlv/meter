import Foundation
import Testing
@testable import Meter

@Test func weeklyOnlyCodexLimit() throws {
    let json = #"{"rateLimits":{"primary":{"windowDurationMins":10080,"usedPercent":42,"resetsAt":1800000000}}}"#
    let reply = try JSONDecoder().decode(CodexLimits.self, from: Data(json.utf8))
    #expect(try reply.limits() == [Limit(.weekly, remaining: 58, reset: Date(timeIntervalSince1970: 1800000000))])
}

@Test func claudePanelWithColorAndModelLimits() {
    let now = Date()
    let text = "\u{1B}[31mCurrent\u{1B}[1Csession\u{1B}[0m 12% used Resets in 2h 4m\nCurrent week (all models) 68% left\nCurrent week (Sonnet) 9% used"
    let rows = ClaudePanel.limits(ClaudePanel.plain(Data(text.utf8)), now: now)
    #expect(rows == [Limit(.session, remaining: 88, reset: now.addingTimeInterval(7440)), Limit(.weekly, remaining: 68)])
    #expect(ClaudePanel.limits("Current week (Opus) 36% used").isEmpty)
    #expect(ClaudePanel.limits("Loading…").isEmpty)
}

@Test func countdownAndExpiry() {
    let now = Date()
    let session = Limit(.session, remaining: 15, reset: now.addingTimeInterval(60))
    let weekly = Limit(.weekly, remaining: 45, reset: now.addingTimeInterval(266400))
    let connection = Connection(limits: [session, weekly], updated: now)
    #expect(session.countdown(at: now) == "1m")
    #expect(weekly.countdown(at: now) == "3d 2h")
    #expect(connection.validLimits(at: now.addingTimeInterval(61)) == [weekly])
    #expect(connection.validLimits(at: now.addingTimeInterval(600)).isEmpty)
}

@Test func claudeClockAndCalendarResets() throws {
    let calendar = Calendar(identifier: .gregorian)
    let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 16, hour: 21)))
    let clocks = ClaudePanel.limits("Current session 30% used Resets 1:30am (Europe/Copenhagen) Current week (all models) 10% used Resets Dec 19, 9am", now: now)
    #expect(clocks.map { $0.countdown(at: now) } == ["4h 30m", "2d 12h"])
    #expect(ClaudePanel.resetDate("resets in 2h14m", now: now) == now.addingTimeInterval(8040))
}

@Test func onlyOpenAIAuthURLs() throws {
    _ = try SignInPage(url: #require(URL(string: "https://auth.openai.com/oauth/authorize")))
    for url in ["http://auth.openai.com", "https://auth.openai.com.example.org", "file:///tmp/other"] {
        #expect(throws: ClientError.browser) { try SignInPage(url: #require(URL(string: url))) }
    }
}
