import SwiftUI

struct MessageTimestamp: View {
    let date: Date

    var body: some View {
        let clock = Date.FormatStyle.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits)
        let short = Calendar.current.isDateInToday(date) ? clock : clock.month().day()
        Text(date, format: short)
            .font(.system(size: 10)).monospacedDigit().foregroundStyle(.secondary)
            .fixedSize(horizontal: true, vertical: false)
            .help(date.formatted(date: .abbreviated, time: .standard))
            .accessibilityLabel("发送时间：\(date.formatted(date: .abbreviated, time: .shortened))")
    }
}
