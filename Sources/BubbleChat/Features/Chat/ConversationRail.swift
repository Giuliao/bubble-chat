import SwiftUI
import ChatCore

struct ConversationGuideFrames: PreferenceKey {
    static var defaultValue: [UUID: Anchor<CGRect>] { [:] }
    static func reduce(value: inout [UUID: Anchor<CGRect>], nextValue: () -> [UUID: Anchor<CGRect>]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

/// Occupies only the left gutter. The preview is drawn over the conversation without intercepting clicks.
struct ConversationRail: View {
    static let gutter: CGFloat = 36
    let guide: ConversationGuide
    let frames: [UUID: Anchor<CGRect>]
    let hovered: Int?
    let onHover: (Int, Bool) -> Void
    let jump: (UUID) -> Void
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        GeometryReader { viewport in
            let height = viewport.size.height
            let slot: CGFloat = 15
            let buckets = ConversationGuide.buckets(entryCount: guide.entries.count,
                                                   limit: Int(max(0, (height - 16) / slot)))
            let top = max(0, (height - CGFloat(buckets.count) * slot) / 2)
            let readingLine = min(18, height * 0.22)
            let active = guide.activeIndex(frames: frames.mapValues { viewport[$0] },
                                           readingLine: readingLine, viewportHeight: height)
            if !buckets.isEmpty {
                VStack(spacing: 0) {
                    ForEach(buckets.indices, id: \.self) { i in
                        let range = buckets[i]
                        let index = active.flatMap { range.contains($0) ? $0 : nil } ?? range.lowerBound
                        let entry = guide.entries[hovered.flatMap { range.contains($0) ? $0 : nil } ?? index]
                        let activeTick = active.map(range.contains) ?? false
                        let hoveredTick = hovered.map(range.contains) ?? false
                        Button { jump(entry.id) } label: {
                            Capsule().fill(Color.primary.opacity(activeTick ? 0.88 : hoveredTick ? 0.65 : 0.24))
                                .frame(width: activeTick ? 20 : hoveredTick ? 16 : 8, height: 2)
                                .padding(.leading, 9)
                                .frame(width: Self.gutter, height: slot, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(ConversationGuide.preview(entry.title, limit: 70))
                        .accessibilityHint(range.count == 1 ? "跳到这条对话" : "跳到这一段对话，共 \(range.count) 条")
                        .accessibilityAddTraits(activeTick ? .isSelected : [])
                        .onHover { inside in onHover(inside ? index : (hoveredTick ? hovered ?? index : index), inside) }
                        .contextMenu {
                            if range.count > 1 {
                                ForEach(range, id: \.self) { n in
                                    let target = guide.entries[n]
                                    Button(ConversationGuide.preview(target.title, limit: 52)) { jump(target.id) }
                                }
                            }
                        }
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel("对话导航")
                .padding(.top, top)
                .onHover { if !$0, let hovered { onHover(hovered, false) } }
            }
            if height >= 115, let hovered, guide.entries.indices.contains(hovered),
               let i = buckets.firstIndex(where: { $0.contains(hovered) }) {
                let width = min(288, max(1, viewport.size.width - Self.gutter - 18))
                let y = min(height - 112, max(5, top + (CGFloat(i) + 0.5) * slot - 51))
                preview(guide.entries[hovered])
                    .frame(width: width, height: 104, alignment: .topLeading)
                    .offset(x: Self.gutter + 2, y: y)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }

    private func preview(_ entry: ConversationGuide.Entry) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(verbatim: ConversationGuide.preview(entry.title, limit: 70))
                .font(.system(size: 12, weight: .semibold)).lineLimit(1)
            Text(verbatim: entry.reply.map { ConversationGuide.preview($0, limit: 180, markdown: true) } ?? "还没有回复")
                .font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(3)
            Spacer(minLength: 0)
            if let date = entry.date { MessageTimestamp(date: date) }
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background {
            let shape = RoundedRectangle(cornerRadius: 12)
            if reduceTransparency { shape.fill(Color(nsColor: .windowBackgroundColor)) }
            else { shape.fill(.regularMaterial) }
        }
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.primary.opacity(0.15), lineWidth: 1))
        .shadow(color: .black.opacity(0.18), radius: 6, y: 3)
    }
}
