import MonitoringFeature
import SwiftUI

private final class DiskSettingsDraft: ObservableObject {
    @Published var reviewing = false
    @Published var threshold = "20"
}

struct DiskSpaceSettings: View {
    @Binding var options: DiskMonitorOptions
    @ObservedObject var disk: DiskSpaceMonitor
    @StateObject private var draft = DiskSettingsDraft()

    var body: some View {
        GroupBox("磁盘空间") {
            VStack(alignment: .leading, spacing: 8) {
                Toggle("空间不足时提醒，并请当前 AI 分析", isOn: $options.enabled)
                    .accessibilityIdentifier("settings.disk.enabled")
                Text("开启后，每 5 分钟检查主目录所在卷。低于阈值时，向当前 Agent 提供下载、用户缓存、日志和 Xcode 构建目录中较大文件的名称、相对路径、占用和修改距今天数；不读取文件内容。模型只提供建议，不能执行清理。")
                    .font(.caption).foregroundStyle(.secondary)
                HStack {
                    Text("低于")
                    TextField("20", text: $draft.threshold).frame(width: 62)
                        .accessibilityLabel("磁盘阈值（GB）").onSubmit(applyThreshold)
                    Text("GB 时提醒")
                    Button("应用", action: applyThreshold).disabled(validThreshold == nil || validThreshold == options.effectiveGB)
                }
                if validThreshold == nil { Text("请输入 1 至 10000 的整数。").foregroundStyle(.orange).font(.caption) }
                Text(disk.capacity).monospacedDigit()
                if options.enabled {
                    HStack {
                        Button("立即用 AI 分析") { disk.analyze() }.disabled(disk.busy).accessibilityIdentifier("settings.disk.scan")
                        if disk.analysis != nil {
                            Button("查看分析并决定…") { draft.reviewing = true }.accessibilityIdentifier("settings.disk.review")
                        }
                    }
                    if !disk.message.isEmpty { Text(disk.message).font(.caption) }
                    if let report = disk.report, report.incomplete || report.limited {
                        Text("这是部分样本：有目录无法读取，或已达到扫描和展示上限。").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }.onAppear { draft.threshold = String(options.effectiveGB) }
            .onChange(of: disk.report?.id) { _ in draft.reviewing = false }
            .sheet(isPresented: $draft.reviewing) {
                if let report = disk.report, let analysis = disk.analysis {
                    DiskCleanupReview(report: report, analysis: analysis, disk: disk)
                }
            }
    }
    private var validThreshold: Int? {
        guard let value = Int(draft.threshold), DiskMonitorOptions.range.contains(value) else { return nil }; return value
    }
    private func applyThreshold() {
        guard let value = validThreshold else { return }; options.thresholdGB = value; draft.threshold = String(value)
    }
}

private final class CleanupDialog: ObservableObject { @Published var confirming = false }

private struct DiskCleanupReview: View {
    let report: DiskReport, analysis: DiskAnalysis
    @ObservedObject var disk: DiskSpaceMonitor
    @Environment(\.dismiss) private var dismiss
    @StateObject private var dialog = CleanupDialog()
    private func fileRow(_ n: Int) -> some View {
        let file = report.files[n - 1]
        return Text(verbatim: "F\(n) · \(DiskSpaceMonitor.size(file.bytes)) · ~/\(file.relativePath)")
            .font(.caption).textSelection(.enabled)
    }
    private func label(_ rec: DiskAnalysis.Group.Recommendation) -> String {
        switch rec { case .clean: return "可考虑清理"; case .keep: return "建议保留"; case .review: return "需要判断" }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("AI 磁盘分析").font(.title2.bold())
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    Text(verbatim: analysis.summary).textSelection(.enabled)
                    ForEach(analysis.groups.indices, id: \.self) { i in
                        let group = analysis.groups[i]
                        VStack(alignment: .leading, spacing: 3) {
                            Text(verbatim: "\(i + 1). \(group.title) · \(label(group.recommendation))").bold()
                            Text(verbatim: group.reason)
                            DisclosureGroup("\(group.files.count) 个文件 · \(bytes(group.files))") {
                                ForEach(group.files, id: \.self) { n in fileRow(n).frame(maxWidth: .infinity, alignment: .leading) }
                            }
                        }
                    }
                    if let decision = disk.decision {
                        Divider(); Text("你的决定 · 尚未执行").bold()
                        Text(verbatim: decision.reply)
                        if decision.delete.isEmpty { Text("未列入任何删除项，全部保留。") }
                        else {
                            Text("将永久删除 \(decision.delete.count) 个文件 · \(bytes(decision.delete))").foregroundStyle(.orange)
                            ForEach(decision.delete, id: \.self) { n in fileRow(n) }
                            Text("其余 \(report.files.count - decision.delete.count) 个文件全部保留。").font(.caption)
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            Divider()
            TextField("告诉 AI 你的决定，例如：只清第 1 项，日志都保留", text: $disk.instruction, axis: .vertical)
                .lineLimit(1...4).disabled(disk.busy).accessibilityIdentifier("disk.review.instruction")
            Text(disk.message).font(.caption).foregroundStyle(.secondary)
            HStack {
                Button("关闭") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("生成待确认清单") { disk.prepareDecision() }
                    .disabled(disk.busy || disk.instruction.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || disk.instruction.count > 2000)
                    .accessibilityIdentifier("disk.review.prepare")
                Button("执行清理…") { dialog.confirming = true }.disabled(disk.decision?.delete.isEmpty != false || disk.busy)
                    .accessibilityIdentifier("disk.review.clean")
            }
        }.padding(18).frame(minWidth: 540, idealWidth: 620, minHeight: 360, idealHeight: 480)
            .alert("永久删除清单中的 \(disk.decision?.delete.count ?? 0) 个文件？", isPresented: $dialog.confirming) {
                Button("取消", role: .cancel) {}
                Button("确认永久删除", role: .destructive) { disk.confirm(reportID: report.id); dismiss() }
            } message: { Text("不移入废纸篓，此操作不可撤销。执行前会再次核对文件；实际释放量可能不同。") }
    }
    private func bytes(_ indices: [Int]) -> String { DiskSpaceMonitor.size(indices.reduce(0) { $0 + report.files[$1 - 1].bytes }) }
}
