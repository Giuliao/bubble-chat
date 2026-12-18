import MonitoringFeature
import SwiftUI
import ChatCore

final class CoordinatesDraft: ObservableObject {
    @Published var lat = ""
    @Published var lon = ""
    var initialized = false
}

struct MonitorSettings: View {
    @ObservedObject var monitor: MonitorCoordinator
    @ObservedObject var draft: CoordinatesDraft
    private var location: WeatherLocation? {
        func number(_ s: String) -> Double? { Double(s.trimmingCharacters(in: .whitespaces)) ?? s.floatingPointNumber }
        guard let lat = number(draft.lat), let lon = number(draft.lon) else { return nil }
        return WeatherLocation(latitude: lat, longitude: lon)
    }
    var body: some View {
        SettingsCard("主动提醒", symbol: "bell.badge") {
            DiskSpaceSettings(options: $monitor.options.diskSettings, disk: monitor.disk)
            GroupBox("CPU") {
                VStack(alignment: .leading, spacing: 6) {
                    Toggle("CPU 占用过高时预警", isOn: $monitor.options.cpuEnabled)
                        .accessibilityIdentifier("settings.cpu.enabled")
                    Text("整机 CPU 高于 90% 持续 10 秒时，显示短时占用最高的三个应用，并合计各自的辅助进程。\(monitor.cpuStatus)").font(.caption).foregroundStyle(.secondary)
                    Toggle("允许 Agent 看到 CPU 排行中的应用名", isOn: Binding(
                        get: { monitor.options.shareCPUAppNames == true },
                        set: { monitor.options.shareCPUAppNames = $0 }
                    )).disabled(!monitor.options.cpuEnabled || !monitor.options.piAdviceEnabled)
                        .accessibilityIdentifier("settings.cpu.names")
                    Text("默认只分享名次和占用率。打开后，应用名也可进入聊天上下文；独立进程名仍只在本机显示。").font(.caption).foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            GroupBox("内存") {
                VStack(alignment: .leading, spacing: 6) {
                    Toggle("内存占用超过 90% 时预警", isOn: $monitor.options.memorySettings.enabled)
                        .accessibilityIdentifier("settings.memory.enabled")
                    Text("每 5 秒检查整机已用内存，超阈值时列出内存占用最高的三个应用。低于 85% 后可再次提醒。\(monitor.memoryStatus)").font(.caption).foregroundStyle(.secondary)
                    Toggle("允许 Agent 看到内存排行中的应用名", isOn: $monitor.options.memorySettings.shareAppNames)
                        .disabled(!monitor.options.memorySettings.enabled || !monitor.options.piAdviceEnabled)
                        .accessibilityIdentifier("settings.memory.names")
                    Text("默认只分享名次和用量。开启后，内存排行中的应用名也可进入聊天上下文。").font(.caption).foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            GroupBox("天气") {
                VStack(alignment: .leading, spacing: 9) {
                    Toggle("气温骤变提醒", isOn: $monitor.options.weatherEnabled)
                    HStack(alignment: .bottom) {
                        VStack(alignment: .leading) { Text("纬度 −90…90").font(.caption); TextField("纬度", text: $draft.lat) }; VStack(alignment: .leading) { Text("经度 −180…180").font(.caption); TextField("经度", text: $draft.lon) }
                        Button("应用坐标") { if let location { var v = monitor.options; v.latitude = location.latitude; v.longitude = location.longitude; monitor.options = v } }.disabled(location == nil || location == monitor.options.location)
                    }
                    LabeledContent("3 小时内温差") {
                        Slider(value: $monitor.options.temperatureChange, in: 2...20, step: 1).accessibilityLabel("温差阈值")
                        Text("\(monitor.options.temperatureChange.formatted(.number.precision(.fractionLength(0))))°C").monospacedDigit().frame(width: 40)
                    }
                    Text("需手动填写坐标；仅天气服务 Open-Meteo 接收坐标。\(monitor.weatherStatus)").font(.caption).foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            Toggle("为 CPU、内存和天气提醒生成 Agent 建议", isOn: $monitor.options.piAdviceEnabled)
                .accessibilityIdentifier("settings.monitor.advice")
            Text(monitor.configError ?? "应用排行在本机生成。开启建议后，Agent 会根据排行给出处理方法；是否共享应用名由各自开关控制。不发送独立进程名、路径、聊天或坐标。磁盘 AI 分析单独开启。App 退出后不监控。").font(.caption).foregroundStyle(.secondary)
        }.onAppear {
            guard !draft.initialized else { return }; draft.initialized = true
            draft.lat = monitor.options.latitude.map { String($0) } ?? ""
            draft.lon = monitor.options.longitude.map { String($0) } ?? ""
        }
    }
}

private extension String {
    var floatingPointNumber: Double? { let f = NumberFormatter(); f.numberStyle = .decimal; f.usesGroupingSeparator = false; return f.number(from: self)?.doubleValue }
}
