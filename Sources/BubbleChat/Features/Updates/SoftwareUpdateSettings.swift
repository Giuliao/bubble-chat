import SwiftUI
import AppUpdateFeature

struct SoftwareUpdateSettings: View {
    @ObservedObject var updates: AppUpdates

    var body: some View {
        SettingsCard("软件更新", symbol: "arrow.triangle.2.circlepath") {
            LabeledContent("当前版本", value: updates.version)
            Toggle("启用自动更新", isOn: Binding(get: { updates.automaticChecks }, set: updates.setAutomaticChecks))
                .toggleStyle(.checkbox).disabled(updates.unavailableReason != nil)
                .accessibilityIdentifier("updates.automatic")
            if updates.automaticChecks {
                Toggle("自动下载并在退出时安装", isOn: Binding(get: { updates.automaticDownloads }, set: updates.setAutomaticDownloads))
                    .toggleStyle(.checkbox).padding(.leading, 20)
                    .accessibilityIdentifier("updates.downloads")
            }
            Text(updates.unavailableReason ?? (updates.automaticChecks
                 ? "应用运行时每天检查一次正式版。关闭自动下载后，发现新版会先询问你是否安装。"
                 : "不会在后台检查更新。你仍可手动检查并安装新版。"))
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Button("立即检查更新", action: updates.checkNow).disabled(!updates.canCheck)
                    .accessibilityIdentifier("updates.checkNow")
                Link("查看发布记录", destination: URL(string: "https://github.com/Giuliao/bubble-chat/releases")!)
            }
        }
    }
}
