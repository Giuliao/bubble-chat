import CompanionFeature
import Foundation
import Testing
import ChatCore

struct CompanionActivityTests {
    @Test func reviewsReportedRepliesAndAvoidsRepetitionWithoutVetoingAllHumor() {
        for line in ["从别的窗口转到浏览器，是要查东西，还是单纯换个脑子？", "窗口切换得像接力赛，要不挑个顺手的先待五分钟？", "浏览器一开，又能去各个角落逛逛。"] {
            #expect(CompanionSpeech.review(line, recentLines: []) == .rejected(.narration))
        }
        #expect(CompanionSpeech.review("你是不是卡住了，还是想换个脑子？", recentLines: []) == .rejected(.speculation))
        #expect(CompanionSpeech.review("要不先专注五分钟，效率会更高。", recentLines: []) == .rejected(.coaching))
        #expect(CompanionSpeech.review("忙归忙，有需要就叫我。", recentLines: []) == .rejected(.boilerplate))
        #expect(CompanionSpeech.review("刚才那一段很像括号：合上以后，原句还能接着读。", recentLines: []) == .rejected(.narration))
        let line = "我还挺喜欢那种只解释‘为什么’的代码注释。你喜欢哪种注释？"
        #expect(CompanionSpeech.review(line, recentLines: []) == .line(line))
        #expect(CompanionSpeech.review("我也挺喜欢那种只解释为什么的代码注释，你喜欢哪种注释？", recentLines: [line]) == .rejected(.repeated))
        #expect(CompanionSpeech.review("SKIP。", recentLines: []) == .skip)
        #expect(CompanionSpeech.review(String(repeating: "字", count: 71), recentLines: []) == .rejected(.format))
    }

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

    @Test func foregroundTimingDistinguishesQuickReturnFromOrdinarySwitch() throws {
        let date = Date(timeIntervalSince1970: 86_400)
        var activity = CompanionActivity(), habits = CompanionHabits()
        activity.observe(.coding, event: .applicationActivated, process: 101, uptime: 1, date: date, habits: &habits, learn: false)
        // A long stay is its own hook, never mistaken for a return.
        #expect(activity.cue(at: 60, foreground: 101)?.kind == .settled)
        activity.observe(.browser, event: .applicationActivated, process: 102, uptime: 80, date: date, habits: &habits, learn: false)
        #expect(activity.cue(at: 88, foreground: 102) == nil) // too brief to settle, no switch pattern
        activity.observe(.coding, event: .applicationActivated, process: 101, uptime: 90, date: date, habits: &habits, learn: false)
        let cue = try #require(activity.cue(at: 100, foreground: 101))
        #expect(cue.kind == .quickReturn)
        #expect(CompanionSpeech.activityPrompt(activity.snapshot(at: 100), habits: [], humor: 2, cue: cue).contains("前台至少一分钟"))
        #expect(activity.cue(at: 100, foreground: 102) == nil)
        #expect(activity.cue(at: 400, foreground: 101) == nil)
        activity.breakSequence()
        #expect(activity.cue(at: 100, foreground: 101) == nil)
        #expect(activity.snapshot(at: 100).isEmpty)
    }

    @Test func sustainedSwitchAndRealAlternationIgnoreFocusChurn() {
        let date = Date(timeIntervalSince1970: 86_400)
        var activity = CompanionActivity(), habits = CompanionHabits()
        activity.observe(.coding, event: .applicationActivated, process: 101, uptime: 1, date: date, habits: &habits, learn: false)
        activity.observe(.browser, event: .applicationActivated, process: 102, uptime: 101, date: date, habits: &habits, learn: false)
        #expect(activity.cue(at: 110, foreground: 102) == nil)
        #expect(activity.cue(at: 116, foreground: 102)?.kind == .sustainedSwitch)
        activity.breakSequence()
        for (index, time) in [1.0, 2, 3, 4].enumerated() {
            activity.observe(index.isMultiple(of: 2) ? .coding : .browser, event: .applicationActivated,
                             process: Int32(101 + index % 2), uptime: time, date: date, habits: &habits, learn: false)
        }
        #expect(activity.cue(at: 10, foreground: 102) == nil)
        activity.breakSequence()
        for (index, time) in [1.0, 8, 16, 25].enumerated() {
            activity.observe(index.isMultiple(of: 2) ? .coding : .other, event: .applicationActivated,
                             process: Int32(101 + index % 2), uptime: time, date: date, habits: &habits, learn: false)
        }
        #expect(activity.cue(at: 30, foreground: 102)?.kind == .backAndForth)
    }
    @Test func stayingInOneAppIsEnoughContextToSaySomething() {
        let date = Date(timeIntervalSince1970: 86_400)
        var activity = CompanionActivity(), habits = CompanionHabits()
        // The overwhelmingly common case: no switching at all. This used to end every attempt as
        // weak_context, which is why the feature almost never spoke.
        activity.observe(.terminal, event: .applicationActivated, process: 303, uptime: 1, date: date, habits: &habits, learn: false)
        #expect(activity.cue(at: 10, foreground: 303) == nil)
        let cue = activity.cue(at: 1 + CompanionActivity.settleWindow, foreground: 303)
        #expect(cue?.kind == .settled)
        #expect(activity.cue(at: 400, foreground: 303) == nil)
        // A focused window in the same app keeps the signal, so the hook survives normal use.
        activity.observe(.terminal, event: .windowFocused, process: 303, uptime: 25, date: date, habits: &habits, learn: false)
        #expect(activity.cue(at: 46, foreground: 303)?.kind == .settled)
        // A real switch still describes itself rather than falling back to the generic hook.
        activity.observe(.browser, event: .applicationActivated, process: 304, uptime: 120, date: date, habits: &habits, learn: false)
        #expect(activity.cue(at: 145, foreground: 304)?.kind == .sustainedSwitch)
    }
    @Test func aMenuBarDetourDoesNotWipeTheChainButAPasswordManagerDoes() {
        #expect(CompanionActivity.category(bundleID: "com.apple.systemuiserver", regular: true, ownProcess: false) == .other)
        #expect(CompanionActivity.category(bundleID: "local.bubble-chat.desktop", regular: true, ownProcess: false) == .other)
        #expect(CompanionActivity.category(bundleID: "com.apple.passwords", regular: true, ownProcess: false) == nil)
        #expect(CompanionActivity.breaksContext(bundleID: "com.apple.passwords"))
        #expect(CompanionActivity.breaksContext(bundleID: "com.1password.1password"))
        #expect(!CompanionActivity.breaksContext(bundleID: "com.apple.systemuiserver"))
        #expect(!CompanionActivity.breaksContext(bundleID: "local.bubble-chat.desktop"))
        #expect(!CompanionActivity.breaksContext(bundleID: nil))
    }
    @Test func newAppsResolveToTheirOwnCategory() {
        #expect(CompanionContext(bundleID: "com.jetbrains.datagrip") == .coding)
        #expect(CompanionContext(bundleID: "com.deepseek.dsh") == .terminal)
        #expect(CompanionContext(bundleID: "com.ardia.browser") == .browser)
        #expect(CompanionContext(bundleID: "com.openai.codex") == .coding)
        #expect(CompanionContext(bundleID: "io.github.keycastr") == nil)
    }

    @Test func habitsNeedRepeatedEvidenceAcrossDaysAndExpire() throws {
        let d1 = Date(timeIntervalSince1970: 10 * 86_400), d2 = d1.addingTimeInterval(86_400)
        var activity = CompanionActivity(), habits = CompanionHabits()
        for (time, category, date) in [(1.0, CompanionContext.coding, d1), (5, .browser, d1), (10, .coding, d1), (15, .browser, d1)] {
            activity.observe(category, event: .applicationActivated, process: category == .coding ? 42 : 43, uptime: time, date: date, habits: &habits, learn: true)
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
