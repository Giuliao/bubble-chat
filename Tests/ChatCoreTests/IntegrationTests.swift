import VoiceFeature
import CompanionFeature
import MonitoringFeature
import Foundation
import Testing
@testable import ChatCore

// Opt in: BUBBLE_TEST_PI=/absolute/path/to/pi swift test --disable-xctest
// Exercises the exact ChatSession / PiChild used by the panel against a real Pi process.
struct IntegrationTests {
    @MainActor private func wait(_ label: String, session: ChatSession? = nil, until condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(16)
        while !condition() {
            if let message = session?.notice, session?.phase == .offline || session?.phase == .ready { throw ChatFailure("\(label): \(message)") }
            if Date() >= deadline { throw ChatFailure("等待超时：\(label) (\(String(describing: session?.phase)))") }
            try await Task.sleep(nanoseconds: 15_000_000)
        }
    }
    @MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["BUBBLE_TEST_PI"] != nil))
    func realPiStreamCancelAndResume() async throws {
        let file = FileManager.default, temp = file.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let root = temp.appendingPathComponent("agent"), portFile = temp.appendingPathComponent("port")
        _ = try Configuration.prepare(at: root)
        defer { try? file.removeItem(at: temp) }
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("scripts/mock-provider.py")
        let server = Process(); server.executableURL = URL(fileURLWithPath: "/usr/bin/python3"); server.arguments = [fixture.path, portFile.path]; try server.run()
        defer { if server.isRunning { server.terminate(); server.waitUntilExit() } }
        try await wait("本地模拟端点") { file.fileExists(atPath: portFile.path) }
        let port = try String(contentsOf: portFile, encoding: .utf8)
        let providers: Object = ["providers": ["bubble-fixture": ["baseUrl": "http://127.0.0.1:\(port)/v1", "api": "openai-completions", "apiKey": "dummy", "models": [["id": "test"]]]]]
        // Stand-in for a user's existing CLI profile: no --model and no credentials in the app profile.
        let profile = temp.appendingPathComponent(".pi/agent")
        try file.createDirectory(at: profile, withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: providers).write(to: profile.appendingPathComponent("models.json"))
        let defaults: Object = ["defaultProvider": "bubble-fixture", "defaultModel": "test", "retry": ["enabled": true, "maxRetries": 1, "baseDelayMs": 100]]
        try JSONSerialization.data(withJSONObject: defaults).write(to: profile.appendingPathComponent("settings.json"))
        let app = ["piPath": ProcessInfo.processInfo.environment["BUBBLE_TEST_PI"]!]
        try JSONSerialization.data(withJSONObject: app).write(to: root.appendingPathComponent("app.json"))
        let env = ["HOME": temp.path, "PATH": ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin", "PI_OFFLINE": "1", "PI_TELEMETRY": "0", "NO_PROXY": "127.0.0.1,localhost"]
        var chat = ChatSession(root: root, environment: env)
        defer { chat.close {} }
        chat.connect(); try await wait("握手", session: chat) { chat.phase == .ready }
        var packets: [(id: UUID, text: String, final: Bool)] = []
        let subscription = chat.liveOutput.sink { packets.append($0) }; defer { subscription.cancel() }
        chat.send("hello 🫧\nsecond line")
        try await wait("增量", session: chat) { chat.phase == .generating && chat.lines.last?.text == "气泡" }
        try await wait("完成", session: chat) { chat.phase == .ready }; #expect(chat.lines.last?.text == "气泡就绪")
        #expect(packets.contains { $0.text == "气泡" && !$0.final }); #expect(packets.last?.text == "气泡就绪"); #expect(packets.last?.final == true)
        #expect(Set(packets.map(\.id)).count == 1)
        let firstReplyKey = try #require(chat.lines.last?.unreadKey)
        var stopped = false; chat.close { stopped = true }; try await wait("退出") { stopped }
        chat = ChatSession(root: root, environment: env)
        var restoredBubble = false; let restoreListener = chat.liveOutput.sink { _ in restoredBubble = true }; defer { restoreListener.cancel() }
        chat.connect(); try await wait("恢复", session: chat) { chat.phase == .ready }; #expect(!restoredBubble)
        #expect(chat.lines.map(\.text) == ["hello 🫧\nsecond line", "气泡就绪"])
        #expect(chat.lines.last?.unreadKey == firstReplyKey)
        chat.send("cancel-demo"); try await wait("可中断的回复", session: chat) { chat.lines.last?.text == "气泡" }; chat.abort()
        try await wait("取消", session: chat) { chat.phase == .ready }; #expect(chat.notice == "已停止生成。")
        chat.newSession(); try await wait("新会话", session: chat) { chat.phase == .ready }; #expect(chat.lines.isEmpty)
        var statuses: [String] = []; let statusSub = chat.sendFailure.sink { statuses.append($0) }; defer { statusSub.cancel() }
        chat.send("503-demo")
        try await wait("503 最终状态") { chat.phase == .ready }
        #expect(chat.notice?.contains("503") == true); #expect(statuses.count == 1 && statuses[0].contains("模型服务暂不可用")); #expect(!chat.lines.contains { $0.role == "assistant" })
        chat.send("recover"); try await wait("服务恢复", session: chat) { chat.phase == .ready }; #expect(chat.lines.last?.text == "气泡就绪"); #expect(chat.notice == nil)
        let files = try file.subpathsOfDirectory(atPath: root.appendingPathComponent("sessions").path); #expect(files.contains { $0.hasSuffix(".jsonl") })
        for name in ["models.json", "auth.json"] { #expect(!file.fileExists(atPath: root.appendingPathComponent(name).path)) }
        let profileFiles = try file.subpathsOfDirectory(atPath: profile.path)
        #expect(!profileFiles.contains { $0.hasSuffix(".jsonl") })
        let savedSessions = try file.subpathsOfDirectory(atPath: root.appendingPathComponent("sessions").path)
        let advisor = IsolatedPiRequester(root: root, environment: env); defer { advisor.cancel() }
        var advice: String?, adviserFinished = false
        #expect(advisor.request(prompt: MonitorAlert.cpu(latest: 95, peak: 98, duration: 10).advicePrompt()) { text in advice = text; adviserFinished = true })
        #expect(!advisor.request(prompt: MonitorAlert.weather(nowC: 22, forecastC: 12, minutesAhead: 60).advicePrompt()) { _ in })
        try await wait("独立 pi 建议") { adviserFinished }
        #expect(advice == "气泡就绪")
        adviserFinished = false; advice = nil
        var trace: [String] = []
        var context = CompanionActivity(), habits = CompanionHabits()
        let date = Date()
        context.observe(.coding, event: .applicationActivated, process: 101, uptime: 1, date: date, habits: &habits, learn: false)
        context.observe(.browser, event: .applicationActivated, process: 102, uptime: 90, date: date, habits: &habits, learn: false)
        context.observe(.coding, event: .applicationActivated, process: 101, uptime: 100, date: date, habits: &habits, learn: false)
        let cue = try #require(context.cue(at: 112, foreground: 101))
        let prompt = CompanionSpeech.activityPrompt(context.snapshot(at: 112), habits: [], humor: 2, cue: cue)
        #expect(advisor.request(prompt: prompt, trace: { trace.append($0) }) { text in advice = text; adviserFinished = true })
        try await wait("独立 pi 随口聊") { adviserFinished }
        let opener = "我还挺喜欢那种只解释“为什么”的代码注释。你喜欢哪种注释？"
        #expect(CompanionSpeech.review(advice ?? "", recentLines: []) == .line(opener))
        #expect(trace == ["child_started", "prompt_queued", "rpc_accepted", "reply_received"])
        adviserFinished = false; advice = nil; trace.removeAll()
        #expect(advisor.request(prompt: prompt + "\nquality-reject-demo", trace: { trace.append($0) }) { text in advice = text; adviserFinished = true })
        try await wait("拦截随口聊低质量回复") { adviserFinished }
        #expect(CompanionSpeech.review(advice ?? "", recentLines: []) == .rejected(.narration))
        #expect(trace.last == "reply_received")
        adviserFinished = false; advice = nil; trace.removeAll()
        #expect(advisor.request(prompt: "503-demo", trace: { trace.append($0) }) { text in advice = text; adviserFinished = true })
        try await wait("独立 pi 服务不可用") { adviserFinished }
        #expect(advice == nil)
        #expect(trace.last == "provider_http_503")
        #expect(!trace.joined().contains("model service is unavailable"))
        adviserFinished = false; advice = nil
        #expect(advisor.request(prompt: CompanionSpeech.selectionPrompt("用户确认的测试选区")) { text in advice = text; adviserFinished = true })
        try await wait("独立 pi 选区讨论") { adviserFinished }
        #expect(advice == "气泡就绪")
        #expect(try file.subpathsOfDirectory(atPath: root.appendingPathComponent("sessions").path) == savedSessions)
        #expect(chat.lines.last?.text == "气泡就绪")

        let activity = ActivityHistory(root: root)
        activity.record(opener, source: .conversation)
        activity.record("不应随回复发送的另一条消息", source: .conversation)
        let selected = try #require(activity.messages.first)
        let userReply = "为什么偏爱这种？"
        #expect(!chat.send("  ", replyingTo: selected))
        #expect(chat.send(userReply, replyingTo: selected))
        #expect(chat.lines.last?.text == userReply && chat.lines.last?.quote == opener)
        try await wait("接着聊", session: chat) { chat.phase == .ready }
        let followUp = "我更喜欢解释缘由的，过几个月回来看还知道自己为什么这么写。"
        #expect(chat.lines.last?.text == followUp)
        stopped = false; chat.close { stopped = true }; try await wait("退出引用会话") { stopped }
        chat = ChatSession(root: root, environment: env)
        chat.connect(); try await wait("恢复带引用的会话", session: chat) { chat.phase == .ready }
        #expect(chat.lines.dropLast().last?.text == userReply && chat.lines.dropLast().last?.quote == opener)
        #expect(chat.lines.last?.text == followUp)
        #expect(activity.messages.count == 2)

        // Feed a fixture transcript through the same consent state and main session used by the HUD.
        var voice = VoiceTurn(), voicePackets: [String] = []
        let voiceSub = chat.liveOutput.sink { if $0.final { voicePackets.append($0.text) } }; defer { voiceSub.cancel() }
        let previousCount = chat.lines.count
        let start = voice.toggleRecording(), stop = voice.requestSend()
        let beforeFinal = voice.takeSendCandidate()
        #expect(start == .start && stop && beforeFinal == nil)
        let result = voice.complete(" 我想接着聊这个话题 ")
        #expect(result == .ready("我想接着聊这个话题"))
        #expect(chat.lines.count == previousCount && voicePackets.isEmpty)
        let candidate = voice.takeSendCandidate()
        let confirmed = try #require(candidate)
        let duplicate = voice.takeSendCandidate()
        #expect(duplicate == nil)
        #expect(chat.send(confirmed))
        try await wait("按一次 Enter 后的气泡回复", session: chat) { chat.phase == .ready }
        #expect(chat.lines.count == previousCount + 2)
        #expect(chat.lines.dropLast().last?.text == confirmed)
        #expect(voicePackets == ["气泡就绪"])
        #expect(activity.messages.count == 2)
        let active = try #require(chat.currentSessionFile)
        let beforeDiagnostic = try Data(contentsOf: active)
        adviserFinished = false
        #expect(advisor.request(prompt: "日志专用秘密-demo") { _ in adviserFinished = true })
        try await wait("隔离诊断") { adviserFinished }
        #expect(try Data(contentsOf: active) == beforeDiagnostic)
        let push = "测试提醒：预计降温十度。"
        let deliveryID = UUID()
        var recorded: Bool?
        let packetCount = voicePackets.count
        chat.recordDelivery(push, source: .monitor, id: deliveryID) { recorded = $0 }
        // Enter may arrive before the context append is acknowledged.
        #expect(chat.send("语音接天气-demo"))
        try await wait("主动消息与语音接话") { recorded != nil && chat.phase == .ready && !chat.managingDelivery }
        #expect(recorded == true)
        #expect(chat.lines.suffix(3).map(\.text) == [push, "语音接天气-demo", "看到提醒，建议带外套。"])
        #expect(voicePackets.count == packetCount + 1)

        let archive = chat.archive
        let entries = try archive.list()
        let prior = try #require(entries.first { $0.file != active })
        let current = try #require(entries.first { $0.file == active })
        let beforePreview = try Data(contentsOf: prior.file)
        let preview = try archive.preview(prior)
        #expect(preview.first?.text == "hello 🫧\nsecond line")
        #expect(chat.currentSessionFile == active && chat.lines.last?.text == "看到提醒，建议带外套。")
        #expect(try Data(contentsOf: prior.file) == beforePreview)
        chat.resume(prior)
        try await wait("切回旧会话") { chat.phase == .ready && chat.currentSessionFile == prior.file }
        #expect(!chat.lines.contains { $0.id == deliveryID })
        #expect(chat.send("语音接天气-demo"))
        try await wait("会话隔离") { chat.phase == .ready }
        #expect(chat.lines.last?.text == "缺少提醒，无法接话。")
        chat.resume(current)
        try await wait("恢复主动消息会话") { chat.phase == .ready && chat.currentSessionFile == active }
        #expect(chat.lines.contains { $0.id == deliveryID && $0.source == .monitor })
        // The older selected session must reopen even though the other file is newer.
        stopped = false; chat.close { stopped = true }; try await wait("退出") { stopped }
        chat = ChatSession(root: root, environment: env)
        chat.connect(); try await wait("按上次选择恢复") { chat.phase == .ready && chat.currentSessionFile == active }
        #expect(chat.lines.filter { $0.id == deliveryID }.count == 1)
        chat.newSession(); try await wait("新建空会话") { chat.phase == .ready && chat.currentSessionFile != active }
        let emptyFile = try #require(chat.currentSessionFile)
        stopped = false; chat.close { stopped = true }; try await wait("退出空会话") { stopped }
        chat = ChatSession(root: root, environment: env)
        chat.connect(); try await wait("恢复空会话") { chat.phase == .ready && chat.currentSessionFile == emptyFile }
        #expect(chat.lines.isEmpty)
        var firstPush: Bool?
        chat.recordDelivery(push, source: .monitor, id: UUID()) { firstPush = $0 }
        try await wait("没有用户消息时保存推送") { firstPush != nil }
        #expect(firstPush == true)
        stopped = false; chat.close { stopped = true }; try await wait("清理子进程") { stopped }
        chat = ChatSession(root: root, environment: env)
        chat.connect(); try await wait("重启后恢复只有推送的会话") { chat.phase == .ready && chat.currentSessionFile == emptyFile }
        #expect(chat.lines.map(\.text) == [push])
        let rssPi = IsolatedPiRequester(root: root, environment: env, output: .structured)
        defer { rssPi.cancel() }
        let beforeRSS = try Data(contentsOf: emptyFile)
        var rawDigest: String?
        #expect(rssPi.request(prompt: "你为用户整理 RSS 增量 — fixture") { rawDigest = $0 })
        try await wait("隔离进程返回结构化 RSS 摘要") { rawDigest != nil }
        let raw = try #require(rawDigest)
        #expect(raw.count > 180 && raw.contains("\n"))
        #expect(try Data(contentsOf: emptyFile) == beforeRSS)
        let body = "RSS 测试概要\n1. 测试文章：内容来自订阅源。"
        let rssID = UUID()
        var rssRecorded: Bool?
        chat.recordDelivery(body, source: .rss, id: rssID) { rssRecorded = $0 }
        try await wait("RSS 摘要入主会话") { rssRecorded != nil }
        #expect(rssRecorded == true)
        #expect(try chat.archive.containsDelivery(rssID, source: .rss, named: emptyFile.lastPathComponent))
        rssRecorded = nil
        chat.recordDelivery(body, source: .rss, id: rssID) { rssRecorded = $0 }
        #expect(rssRecorded == true && chat.lines.filter { $0.id == rssID }.count == 1)
        #expect(chat.send("语音接RSS-demo"))
        try await wait("RSS 语音接话保留上下文", session: chat) { chat.phase == .ready }
        #expect(chat.lines.last?.text == "接着聊，这是 RSS 的第一条。")
        let original = chat.lines
        let cli = fixture.deletingLastPathComponent().appendingPathComponent("mock-codex.py")
        let codex = temp.appendingPathComponent("mock-codex")
        try file.copyItem(at: cli, to: codex)
        try file.setAttributes([.posixPermissions: 0o700], ofItemAtPath: codex.path)
        var config = try Configuration.prepare(at: root); config.codexPath = codex.path
        try config.saveConnection(at: root)
        #expect(chat.switchAgent("codex"))
        try await wait("切到 Codex", session: chat) { chat.phase == .ready && chat.agentID == "codex" }
        #expect(chat.currentSessionFile == emptyFile && chat.lines == original)
        #expect(chat.send("Codex 留下这句"))
        try await wait("Codex 回复", session: chat) { chat.phase == .ready }
        #expect(chat.lines.last?.text == "Codex 回复")
        let crossBackend = chat.lines
        #expect(chat.switchAgent("pi"))
        try await wait("切回 Pi", session: chat) { chat.phase == .ready && chat.agentID == "pi" }
        #expect(chat.lines == crossBackend)
        #expect(chat.send("验证跨后端上下文"))
        try await wait("Pi 收到角色和顺序", session: chat) { chat.phase == .ready }
        #expect(chat.lines.last?.text == "角色和顺序正确")
        let beforeReopen = chat.lines
        stopped = false; chat.close { stopped = true }; try await wait("再次清理子进程") { stopped }
        chat = ChatSession(root: root, environment: env)
        chat.connect(); try await wait("恢复跨后端会话", session: chat) { chat.phase == .ready }
        #expect(chat.lines == beforeReopen)
        #expect(chat.lines.filter { $0.text == "Codex 回复" }.count == 1)
        try Data("safe test fixture".utf8).write(to: root.appendingPathComponent("workspace/approval-fixture.txt"))
        #expect(chat.send("pi-tool-approval-demo"))
        try await wait("Pi 显示工具审批") { chat.approval != nil }
        let request = try #require(chat.approval)
        #expect(request.title == "Pi 工具：read" && request.details.contains("approval-fixture.txt"))
        chat.answerApproval(request.id, allow: false)
        try await wait("Pi 拒绝后继续") { chat.phase == .ready }
        #expect(chat.approval == nil && chat.lines.last?.text == "Pi 未读取测试文件")
        #expect(chat.send("pi-tool-approval-demo"))
        try await wait("Pi 再次请求审批") { chat.approval != nil }
        let next = try #require(chat.approval)
        chat.answerApproval(next.id, allow: true)
        try await wait("Pi 批准后继续") { chat.phase == .ready }
        #expect(chat.approval == nil && chat.lines.last?.text == "Pi 已读取测试文件")
        config.piPermission = .fullAccess; try config.saveConnection(at: root)
        let approvedTranscript = chat.lines
        chat.applyConnectionChanges(for: ["pi"])
        try await wait("Pi 重连并应用完全访问", session: chat) { chat.phase == .ready && !chat.connectionNeedsReload }
        #expect(chat.currentSessionFile == emptyFile && chat.lines == approvedTranscript)
        #expect(chat.send("pi-tool-approval-demo"))
        try await wait("Pi 完全访问跳过审批", session: chat) { chat.phase == .ready }
        #expect(chat.approval == nil && chat.lines.last?.text == "Pi 已读取测试文件")
        stopped = false; chat.close { stopped = true }; try await wait("关闭恢复会话") { stopped }
    }
}
