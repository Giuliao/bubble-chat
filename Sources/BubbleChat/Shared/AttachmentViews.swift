import AppKit
import SwiftUI
import ChatCore
import BubbleDesktop

@MainActor
private final class ThumbnailLoader: ObservableObject {
    @Published var image: NSImage?
    private var loadedURL: URL?

    func load(_ url: URL) async {
        if loadedURL == url, image != nil { return }
        let data = await Task.detached(priority: .utility) { try? Data(contentsOf: url) }.value
        guard !Task.isCancelled else { return }
        loadedURL = url
        image = data.flatMap { NSImage(data: $0) }
    }
}

struct AttachmentThumbnail: View {
    let url: URL
    var width: CGFloat = 24
    var height: CGFloat = 24
    @StateObject private var loader = ThumbnailLoader()

    var body: some View {
        Group {
            if let image = loader.image {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
            } else {
                Image(systemName: "photo").font(.system(size: min(width, height) * 0.45))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: width, height: height)
        .background(Color.primary.opacity(0.06))
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .task(id: url) { await loader.load(url) }
    }
}

/// Compact chips shown above the composer.
struct ComposerAttachmentStrip: View {
    let attachments: [ChatAttachment]
    let remove: (ChatAttachment) -> Void
    let copyFailed: () -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(attachments) { item in
                    HStack(spacing: 5) {
                        if item.kind == .image {
                            AttachmentThumbnail(url: item.url, width: 22, height: 22)
                        } else {
                            Image(nsImage: NSWorkspace.shared.icon(forFile: item.path))
                                .resizable().frame(width: 16, height: 16)
                        }
                        Text(item.name).font(.system(size: 11, weight: .medium)).lineLimit(1)
                        Button { remove(item) } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("移除 \(item.name)")
                        .accessibilityLabel("移除附件 \(item.name)")
                    }
                    .padding(.leading, 6).padding(.trailing, 4).padding(.vertical, 3)
                    .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .help(item.abbreviatedPath)
                    .contextMenu {
                        if item.kind == .image {
                            Button("复制图片") {
                                Task {
                                    if !(await ImageClipboard.copyImage(at: item.url, to: .general)) { copyFailed() }
                                }
                            }
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("附件")
    }
}

/// Attachments rendered under a sent chat message.
struct MessageAttachments: View {
    let attachments: [ChatAttachment]
    var onReference: ((ChatAttachment) -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(attachments) { item in
                attachment(item)
                    .modifier(ReferenceContextMenu(item: item, onReference: onReference))
            }
        }
    }

    @ViewBuilder private func attachment(_ item: ChatAttachment) -> some View {
        switch item.kind {
        case .image:
            Button { NSWorkspace.shared.open(item.url) } label: {
                VStack(alignment: .leading, spacing: 3) {
                    AttachmentThumbnail(url: item.url, width: 132, height: 96)
                    Text(item.name).font(.caption2).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.middle).frame(maxWidth: 132, alignment: .leading)
                }
            }
            .buttonStyle(.plain)
            .help("打开 \(item.abbreviatedPath)")
            .accessibilityLabel("打开图片 \(item.name)")
        default:
            HStack(spacing: 7) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: item.path))
                    .resizable().frame(width: 18, height: 18)
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.name).font(.system(size: 11.5, weight: .medium)).lineLimit(1)
                    Text(item.abbreviatedPath).font(.system(size: 10)).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.middle)
                }
                Spacer(minLength: 2)
                Button { NSWorkspace.shared.open(item.url) } label: {
                    Image(systemName: "arrow.up.right.square").foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("打开 \(item.abbreviatedPath)")
                .accessibilityLabel("打开 \(item.name)")
            }
            .padding(.horizontal, 7).padding(.vertical, 5)
            .background(Color.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
    }
}

private struct ReferenceContextMenu: ViewModifier {
    let item: ChatAttachment
    let onReference: ((ChatAttachment) -> Void)?

    @ViewBuilder func body(content: Content) -> some View {
        if let onReference {
            content.contextMenu {
                Button("引用到输入框") { onReference(item) }
            }
        } else {
            content
        }
    }
}
