import Foundation

public struct CompanionOptions: Codable, Equatable {
    public var enabled = false
    public var usePi = true
    public var humor = 2.0
    public var randomness = 0.35
    public var quietMinutes = 5.0
    public init() {}
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try values.decodeIfPresent(Bool.self, forKey: .enabled) ?? enabled
        usePi = try values.decodeIfPresent(Bool.self, forKey: .usePi) ?? usePi
        humor = try values.decodeIfPresent(Double.self, forKey: .humor) ?? humor
        randomness = try values.decodeIfPresent(Double.self, forKey: .randomness) ?? randomness
        quietMinutes = try values.decodeIfPresent(Double.self, forKey: .quietMinutes) ?? quietMinutes
    }
    public var normalized: Self {
        var copy = self
        copy.humor = min(4, max(0, humor)); copy.randomness = min(1, max(0, randomness)); copy.quietMinutes = min(30, max(2, quietMinutes))
        return copy
    }
}

/// Strict allowlist. We never inspect windows, titles, URLs, accessibility trees or keystrokes.
public enum CompanionContext: String, CaseIterable {
    case coding = "编辑器", browser = "浏览器", files = "文件管理", notes = "笔记"
    public init?(bundleID: String) {
        switch bundleID {
        case "com.apple.dt.Xcode", "com.microsoft.VSCode", "com.todesktop.230313mzl4w4u92", "dev.zed.Zed", "com.sublimetext.4": self = .coding
        case "com.apple.Safari", "com.google.Chrome", "org.mozilla.firefox", "com.microsoft.edgemac", "com.brave.Browser": self = .browser
        case "com.apple.finder": self = .files
        case "com.apple.Notes", "md.obsidian": self = .notes
        default: return nil
        }
    }
}

public struct CompanionGate {
    private var last: TimeInterval?
    public init() {}
    public func proposal(now: TimeInterval, options: CompanionOptions, roll: Double, jitter: Double) -> TimeInterval? {
        let o = options.normalized
        guard o.enabled, o.randomness > 0, roll < o.randomness,
              last.map({ now - $0 >= o.quietMinutes * 60 }) ?? true else { return nil }
        return 12 + 48 * min(1, max(0, jitter))
    }
    public mutating func record(at now: TimeInterval) { last = now }
}

public enum CompanionSpeech {
    public static func local(_ context: CompanionContext, humor: Double, variant: Int) -> String {
        let voices: [[String]]
        switch context {
        case .coding: voices = [["切到编辑器了，需要时可以随时找我。", "编辑器在前台，我先安静一会儿。"], ["编辑器到位，灵感可以慢一点来。", "要是卡住了，先把问题缩小一圈。"], ["光标开始上班了，我负责不在旁边指手画脚。", "先别急着重构，代码还没来得及紧张呢。"]]
        case .browser: voices = [["切到浏览器了，我不会读取网页内容。", "浏览器在前台，需要时叫我。"], ["愿这次打开的页面正好是你要找的。", "查完这一页，也可以给眼睛放个小假。"], ["浏览器上线。先说好，标签页不算待办清单。", "要是迷路了，返回键还是老朋友。"]]
        case .files: voices = [["切到文件管理了。", "文件管理在前台，我不读取文件。"], ["希望你要找的文件不用翻太多层。", "找到之后，不妨给文件起个以后认得出的名字。"], ["如果看到‘最终版_真的最终版’，我什么都没说。", "文件夹套文件夹，像在拆一套俄罗斯套娃。"]]
        case .notes: voices = [["切到笔记了，放心，我不读取笔记内容。", "随时可以把想聊的那句发给我。"], ["想法可以先记下来，措辞晚点再挑。", "先记下一句，也算留住了一个念头。"], ["灵感要跑就先记下来，它一般不肯签收回执。", "标题可以晚一点想，空白页又不会扣分。"]]
        }
        let level = humor <= 0 ? 0 : (humor >= 3 ? 2 : 1)
        return voices[level][variant % 2 == 0 ? 0 : 1]
    }
    public static func contextPrompt(_ context: CompanionContext, humor: Double) -> String {
        "写一句简短的中文桌面陪伴气泡，不超过45字。幽默程度 \(Int(min(4, max(0, humor))))/4；0=平实，4=俏皮但不嘲讽。唯一事实：用户切换到了「\(context.rawValue)」类应用。不要猜测他在看什么、输入什么或做什么；不要假装看得到屏幕。只输出气泡正文。"
    }
}
