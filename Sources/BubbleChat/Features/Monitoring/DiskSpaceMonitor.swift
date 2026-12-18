import Combine
import Foundation
import MonitoringFeature

@MainActor final class DiskSpaceMonitor: ObservableObject {
    typealias Ask = @MainActor (String) async throws -> String
    @Published private(set) var capacity = "未启用"
    @Published private(set) var report: DiskReport?
    @Published private(set) var analysis: DiskAnalysis?
    @Published private(set) var decision: DiskAnalysis.Decision?
    @Published private(set) var message = ""
    @Published private(set) var busy = false
    @Published var instruction = "" { didSet { if instruction != oldValue { decision = nil } } }
    private let service: DiskCleanupService, ask: Ask, cancelAI: () -> Void
    private let alert: (String) -> Void
    private var polling: Task<Void, Never>?, work: Task<Void, Never>?
    private var rule = DiskSpaceRule()
    private var running = false, threshold = 20
    private var available: Int64?

    init(service: DiskCleanupService, ask: @escaping Ask, cancelAI: @escaping () -> Void, alert: @escaping (String) -> Void) {
        self.service = service; self.ask = ask; self.cancelAI = cancelAI; self.alert = alert
    }
    func stop() {
        running = false; polling?.cancel(); polling = nil; work?.cancel(); work = nil; cancelAI()
        busy = false; report = nil; analysis = nil; decision = nil; instruction = ""; message = ""; capacity = "未启用"
    }
    func start(_ options: DiskMonitorOptions) {
        stop(); rule = DiskSpaceRule()
        guard options.enabled else { return }
        running = true; threshold = options.effectiveGB; capacity = "正在读取可用空间…"
        polling = Task { [weak self, service] in
            while !Task.isCancelled {
                let bytes = await service.availableBytes()
                guard !Task.isCancelled else { return }
                self?.observe(bytes)
                do { try await Task.sleep(nanoseconds: 300_000_000_000) } catch { return }
            }
        }
    }
    private func observe(_ bytes: Int64?) {
        available = bytes; capacity = bytes.map { "可用空间：" + Self.size($0) } ?? "无法读取可用空间，稍后重试。"
        if rule.shouldAnalyze(available: bytes, thresholdGB: threshold) {
            alert("磁盘空间不足：\(capacity)，低于 \(threshold) GB。到「设置 → 主动提醒 → 磁盘空间」查看 AI 分析，未经确认不会清理。")
            analyze()
        }
    }
    func analyze() {
        guard running, !busy else { return }
        report = nil; analysis = nil; decision = nil; instruction = ""; busy = true; message = "正在本机统计文件占用…"
        work = Task { [weak self, service, ask] in
            do {
                let result = try await service.analyze()
                guard !Task.isCancelled, let self else { return }
                self.report = result
                guard !result.files.isEmpty else { self.busy = false; self.message = "本次扫描范围内没有可供分析的文件。"; return }
                self.message = "正在请当前 AI 分析实际占用与清理风险…"
                let raw = try await ask(DiskAnalysis.prompt(for: result, available: self.available, thresholdGB: self.threshold))
                guard !Task.isCancelled else { return }
                self.analysis = try DiskAnalysis.parse(raw, for: result); self.busy = false
                self.message = "AI 分析已完成。请阅读建议，再用自己的话决定哪些清理、哪些保留。"
            } catch {
                guard !Task.isCancelled, let self else { return }
                self.busy = false
                self.message = self.report == nil ? "无法读取磁盘清单，请重试。" : "未取得有效的 AI 分析。请检查当前 Agent 是否已连接并支持后台请求，再重新分析。没有生成清理计划。"
            }
        }
    }
    func prepareDecision() {
        let text = instruction.trimmingCharacters(in: .whitespacesAndNewlines)
        guard running, !busy, let report, let analysis, !text.isEmpty, text.count <= 2000 else { return }
        decision = nil; busy = true; message = "正在整理你的取舍，不会删除文件…"
        work = Task { [weak self, ask] in
            do {
                let raw = try await ask(analysis.decisionPrompt(for: report, instruction: text))
                guard !Task.isCancelled, let self else { return }
                self.busy = false
                guard self.instruction.trimmingCharacters(in: .whitespacesAndNewlines) == text else { return }
                self.decision = try DiskAnalysis.parseDecision(raw, for: report)
                self.message = "决定已整理，尚未清理。"
            } catch {
                guard !Task.isCancelled, let self else { return }
                self.busy = false; self.message = "AI 未返回可核对的清单，没有清理。可以修改说明后重试。"
            }
        }
    }
    func confirm(reportID: UUID) {
        guard running, !busy, let current = report, current.id == reportID, let decision, !decision.delete.isEmpty else { return }
        let selected = Set(decision.delete.map { current.files[$0 - 1].id })
        report = nil; analysis = nil; self.decision = nil; instruction = ""; busy = true; message = "正在核对并清理已确认的文件…"
        work = Task { [weak self, service] in
            let outcome = await service.cleanConfirmed(current, selected: selected)
            let free = await service.availableBytes()
            guard !Task.isCancelled, let self else { return }
            self.busy = false
            self.message = "已删除 \(outcome.removed) 个文件；已变化、消失或不可核对而跳过 \(outcome.skipped) 个；删除失败 \(outcome.failed) 个。可重新分析。"
            self.available = free; self.capacity = free.map { "可用空间：" + Self.size($0) } ?? "暂时无法读取清理后的可用空间。"
        }
    }
    static func size(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .decimal) }
}
