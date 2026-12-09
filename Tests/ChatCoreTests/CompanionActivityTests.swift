import Foundation
import Testing
import ChatCore

struct CompanionActivityTests {
    @Test func regularAppsAreEligibleWithoutBroadeningTitleConsent() {
        #expect(CompanionActivity.category(bundleID: "test.unknown", regular: true, ownProcess: false) == .other)
        #expect(CompanionActivity.category(bundleID: nil, regular: true, ownProcess: false) == .other)
        #expect(CompanionActivity.category(bundleID: "com.apple.Terminal", regular: true, ownProcess: false) == .terminal)
        #expect(CompanionActivity.category(bundleID: "com.apple.Passwords", regular: true, ownProcess: false) == nil)
        #expect(CompanionActivity.category(bundleID: "test.unknown", regular: false, ownProcess: false) == nil)
        #expect(CompanionActivity.category(bundleID: "test.unknown", regular: true, ownProcess: true) == nil)
        var options = CompanionOptions(); options.shareWindowTitle = true
        #expect(!options.sendsTitle(for: "com.apple.Terminal"))
        #expect(!options.sendsTitle(for: "notion.id"))
        #expect(options.sendsTitle(for: "com.apple.finder"))
    }

    @Test func sequenceIsBoundedAndPromptUsesOnlyRequestLocalAliases() {
        let date = Date(timeIntervalSince1970: 86_400)
        var activity = CompanionActivity(), habits = CompanionHabits()
        activity.observe(.coding, event: .applicationActivated, process: 918273, uptime: 1, date: date, habits: &habits, learn: false)
        activity.observe(.other, event: .applicationActivated, process: 192837, uptime: 3, date: date, habits: &habits, learn: false)
        activity.observe(.coding, event: .applicationActivated, process: 918273, uptime: 6, date: date, habits: &habits, learn: false)
        #expect(activity.observe(.coding, event: .windowFocused, process: 918273, uptime: 8, date: date, habits: &habits, learn: false))
        #expect(!activity.observe(.coding, event: .windowFocused, process: 918273, uptime: 9, date: date, habits: &habits, learn: false))
        let prompt = CompanionSpeech.activityPrompt(activity.snapshot(at: 9), habits: [], humor: 2, title: "Password reset")
        #expect(prompt.contains("应用1（编辑器，切换应用） → 应用2（其他应用，切换应用） → 应用1（编辑器，切换应用） → 应用1（编辑器，切换焦点窗口）"))
        #expect(!prompt.contains("918273") && !prompt.contains("192837") && !prompt.contains("Password reset"))
        for n in 10...30 {
            activity.observe(.browser, event: .applicationActivated, process: Int32(n), uptime: Double(n), date: date, habits: &habits, learn: false)
        }
        #expect(activity.snapshot(at: 30).count == 8)
        #expect(activity.snapshot(at: 400).isEmpty)
        #expect(habits == CompanionHabits())
    }

    @Test func habitsNeedRepeatedEvidenceAcrossDaysAndExpire() throws {
        let d1 = Date(timeIntervalSince1970: 10 * 86_400), d2 = d1.addingTimeInterval(86_400)
        var activity = CompanionActivity(), habits = CompanionHabits()
        for (time, category, date) in [(1.0, CompanionContext.coding, d1), (5, .browser, d1), (10, .coding, d1), (15, .browser, d1)] {
            activity.observe(category, event: .applicationActivated, process: 42, uptime: time, date: date, habits: &habits, learn: true)
        }
        #expect(habits.patterns(relatedTo: activity.snapshot(at: 15), at: d1).isEmpty)
        activity = CompanionActivity()
        activity.observe(.coding, event: .applicationActivated, process: 42, uptime: 1, date: d2, habits: &habits, learn: true)
        activity.observe(.browser, event: .applicationActivated, process: 43, uptime: 5, date: d2, habits: &habits, learn: true)
        let data = try JSONEncoder().encode(habits)
        let restored = try JSONDecoder().decode(CompanionHabits.self, from: data)
        let recent = activity.snapshot(at: 5), patterns = restored.patterns(relatedTo: recent, at: d2)
        #expect(patterns.count == 1 && patterns.first?.from == .coding && patterns.first?.to == .browser)
        #expect(CompanionSpeech.activityPrompt(recent, habits: patterns, humor: 2).contains("过去几天重复出现：编辑器 → 浏览器"))
        #expect(restored.patterns(relatedTo: [], at: d2).isEmpty)
        habits.prune(at: d2.addingTimeInterval(7 * 86_400))
        #expect(habits == CompanionHabits())
    }
}
