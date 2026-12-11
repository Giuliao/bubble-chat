import SwiftUI
import ChatCore

struct AgentApprovalCard: View {
    let request: AgentApproval
    let answer: (Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Label {
                Text(verbatim: request.title).lineLimit(2)
            } icon: {
                Image(systemName: "lock.shield")
            }.font(.callout.weight(.semibold))
            ScrollView {
                Text(verbatim: request.details)
                    .font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }.frame(minHeight: 24, idealHeight: 64, maxHeight: 96)
            HStack {
                Spacer()
                Button("拒绝") { answer(false) }
                Button("仅允许这次") { answer(true) }.buttonStyle(.borderedProminent)
            }
        }.padding(9)
            .background(.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 9))
            .padding(.horizontal, 10).padding(.vertical, 5)
            .accessibilityElement(children: .contain)
    }
}
