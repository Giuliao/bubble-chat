import CompanionFeature
import Foundation
import Testing
import ChatCore

struct CompanionTests {
    @Test func defaultsAndProbability() {
        var options = CompanionOptions(); let gate = CompanionGate()
        #expect(options.enabled && options.usePi && !options.shareWindowTitle)
        options.enabled = false
        #expect(gate.proposal(now: 0, options: options, roll: 0, jitter: 0) == nil)
        options.enabled = true
        #expect(gate.proposal(now: 0, options: options, roll: 0.35, jitter: 1) == nil)
        #expect(gate.proposal(now: 0, options: options, roll: 0, jitter: 0) == 12)
        #expect(gate.proposal(now: 0, options: options, roll: 0, jitter: 1) == 30)
        options.randomness = 0
        #expect(gate.proposal(now: 0, options: options, roll: 0, jitter: 1) == nil)
    }
    @Test func allowanceShrinksTheRollInsteadOfLettingTheDayRunOutEarly() {
        var options = CompanionOptions(); options.randomness = 1
        let gate = CompanionGate()
        #expect(gate.proposal(now: 0, options: options, roll: 0.9, jitter: 0) == 12)
        // A spent budget never opens, but a nearly spent one still leaves a narrow chance.
        #expect(gate.proposal(now: 0, options: options, roll: 0.9, jitter: 0, allowance: 0.35) == nil)
        #expect(gate.proposal(now: 0, options: options, roll: 0.2, jitter: 0, allowance: 0.35) == 12)
        #expect(gate.proposal(now: 0, options: options, roll: 0, jitter: 0, allowance: 0) == nil)
    }
    @Test func dailyBudgetCapsRequestsAndTapersAcrossTheDay() {
        var options = CompanionOptions(); options.dailyLimit = 4
        var budget = CompanionBudget(), day = Date(timeIntervalSince1970: 86_400)
        #expect(budget.allowance(options, at: day) == 1)
        #expect(budget.allows(options, at: day))
        for _ in 0..<4 { budget.record(at: day) }
        #expect(!budget.allows(options, at: day) && budget.allowance(options, at: day) == 0)
        budget.record(at: day)
        #expect(budget.used == 5)
        // A new day resets the tally, so the cap is per day rather than per launch.
        budget.record(at: day.addingTimeInterval(86_400))
        #expect(budget.used == 1 && budget.allows(options, at: day.addingTimeInterval(86_400)))
        #expect(options.normalized.dailyLimit == 4)
        options.dailyLimit = 0
        #expect(options.normalized.dailyLimit == 2)
    }
    @Test func dailyBudgetReleasesQuotaWithTheClock() throws {
        var options = CompanionOptions(); options.dailyLimit = 12
        let calendar = Calendar.current
        func at(_ hour: Int, _ minute: Int = 0) throws -> Date {
            try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 17, hour: hour, minute: minute)))
        }
        var budget = CompanionBudget()
        let early = try at(0, 30)
        #expect(budget.released(options, at: early) == 1)
        #expect(budget.allows(options, at: early))
        budget.record(at: early)
        // The first slot is spent and the clock has not released the next one, so a busy morning
        // cannot take the afternoon's share with it.
        #expect(budget.limit(options, at: early) == .paced)
        #expect(!budget.allows(options, at: early))
        #expect(budget.allowance(options, at: early) == 0)
        let afternoon = try at(13)
        #expect(budget.released(options, at: afternoon) == 7)
        #expect(budget.allows(options, at: afternoon))
        #expect(budget.allowance(options, at: afternoon) == 6.0 / 7.0)
        let late = try at(23, 59)
        #expect(budget.released(options, at: late) == 12)
        for _ in 1..<12 { budget.record(at: late) }
        #expect(budget.limit(options, at: late) == .spent)
        #expect(!budget.allows(options, at: late))
        #expect(budget.allowance(options, at: late) == 0)
    }
    @Test func refundReturnsASlotWhenTheBackendNeverReplied() throws {
        let calendar = Calendar.current
        let date = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 17, hour: 15)))
        var budget = CompanionBudget()
        budget.record(at: date); budget.record(at: date)
        #expect(budget.used == 2)
        budget.refund(at: date)
        #expect(budget.used == 1)
        budget.refund(at: date); budget.refund(at: date)
        #expect(budget.used == 0)
        // A refund from another day must not touch today's tally.
        budget.record(at: date)
        budget.refund(at: date.addingTimeInterval(86_400))
        #expect(budget.used == 1)
    }
    @Test func keepsQuietBetweenComments() {
        var options = CompanionOptions(); options.enabled = true; options.quietMinutes = 5
        var gate = CompanionGate(); gate.record(at: 100)
        #expect(gate.proposal(now: 399, options: options, roll: 0, jitter: 0.5) == nil)
        #expect(gate.proposal(now: 400, options: options, roll: 0, jitter: 0.5) == 21)
    }
    @Test func mapsOnlyAllowlistedApps() {
        #expect(CompanionContext(bundleID: "com.apple.Safari") == .browser)
        #expect(CompanionContext(bundleID: "com.apple.MobileSMS") == nil)
        #expect(CompanionContext(bundleID: "com.example.passwordmanager") == nil)
        let prompt = CompanionSpeech.contextPrompt(.browser, humor: 3)
        #expect(prompt.contains("浏览器") && prompt.contains("3/4") && !prompt.contains("Safari"))
    }
    @Test func inheritsPiDefaultButPreservesExplicitOptOut() throws {
        let missing = try JSONDecoder().decode(CompanionOptions.self, from: Data(#"{"enabled":true}"#.utf8))
        #expect(missing.enabled && missing.usePi)
        let local = try JSONDecoder().decode(CompanionOptions.self, from: Data(#"{"enabled":true,"usePi":false,"humor":4}"#.utf8))
        #expect(local.enabled && !local.usePi && local.humor == 4)
    }
    @Test func titlesUseOneOptInButNeverMigrateOldPerAppConsent() throws {
        var options = try JSONDecoder().decode(CompanionOptions.self, from: Data(#"{"enabled":true,"usePi":true,"shareWindowTitle":true,"titleAppID":"com.apple.dt.Xcode"}"#.utf8))
        #expect(!options.shareWindowTitle && !options.sendsTitle(for: "com.apple.dt.Xcode"))
        options.shareWindowTitle = true
        #expect(options.sendsTitle(for: "com.apple.dt.Xcode"))
        #expect(options.sendsTitle(for: "com.microsoft.VSCode"))
        #expect(!options.sendsTitle(for: "com.apple.Safari"))
        #expect(!options.sendsTitle(for: "com.apple.MobileSMS"))
        let saved = try JSONDecoder().decode(CompanionOptions.self, from: JSONEncoder().encode(options))
        #expect(saved == options)
        options.usePi = false
        #expect(!options.sendsTitle(for: "com.apple.dt.Xcode"))
    }
    @Test func casualRepliesHaveNoBannerAndCanBeSkipped() {
        #expect(CompanionSpeech.casualLine(" 陪伴：先喝口水。 ") == "先喝口水。")
        #expect(CompanionSpeech.casualLine("Pi: 随口聊：SKIP") == nil)
        #expect(CompanionSpeech.casualLine("  ") == nil)
        #expect(CompanionSpeech.casualLine("先喝口水。") == "先喝口水。")
        let prompt = CompanionSpeech.contextPrompt(.browser, humor: 3, event: .windowFocused)
        #expect(prompt.contains("切换焦点窗口") && prompt.contains("浏览器") && prompt.contains("SKIP"))
    }
    @Test func titleAndSelectionPayloadsAreBoundedAndQuoted() throws {
        let generic = CompanionSpeech.contextPrompt(.coding, humor: 2)
        for sensitive in ["Password reset", "验证码", "/Users/test/file", "person@example.test", "重要 "+String(repeating: "a", count: 160)+" token"] {
            #expect(CompanionSpeech.contextPrompt(.coding, humor: 2, title: sensitive) == generic)
        }
        let title = "测试 \"标题\""
        let withTitle = CompanionSpeech.contextPrompt(.coding, humor: 2, title: title)
        let encoded = try JSONEncoder().encode(title)
        #expect(withTitle.hasSuffix(String(decoding: encoded, as: UTF8.self)))
        #expect(CompanionSpeech.selectionExcerpt(" \r\n ") == nil)
        let raw = String(repeating: "幕", count: 600) + "不应发送"
        let excerpt = try #require(CompanionSpeech.selectionExcerpt(raw))
        #expect(excerpt.count == 600)
        #expect(!CompanionSpeech.selectionPrompt(raw).contains("不应发送"))
        let prompt = CompanionSpeech.selectionPrompt("第一行\n第二行\"")
        let line = try #require(prompt.split(separator: "\n").last)
        #expect(try JSONDecoder().decode(String.self, from: Data(line.utf8)) == "第一行\n第二行\"")
    }
    @Test func preferencesRoundTrip() throws {
        var options = CompanionOptions(); options.enabled = true; options.usePi = true; options.humor = 3; options.randomness = 0.7
        let decoded = try JSONDecoder().decode(CompanionOptions.self, from: JSONEncoder().encode(options))
        #expect(decoded == options)
    }
}
