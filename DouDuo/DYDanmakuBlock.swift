import Foundation

/// 弹幕屏蔽词：弹幕里含有其中任何一个词就不出现。忽略大小写、全角半角和空格。
/// 存成一行一个词。
struct DYDanmakuBlock: RawRepresentable, Equatable {
    static let storageKey = "douyin_danmaku_block_v1"
    static let maximumLength = 30

    enum AddResult: Equatable { case added, duplicate, invalid }

    private(set) var words: [String] = []
    private var keys: Set<String> = []

    init() {}

    init?(rawValue: String) {
        for line in rawValue.split(whereSeparator: \.isNewline) { add(String(line)) }
    }

    var rawValue: String { words.joined(separator: "\n") }

    @discardableResult
    mutating func add(_ input: String) -> AddResult {
        let word = input.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        let key = Self.key(word)
        guard !key.isEmpty, word.count <= Self.maximumLength else { return .invalid }
        guard keys.insert(key).inserted else { return .duplicate }
        words.append(word)
        return .added
    }

    mutating func remove(_ word: String) {
        let key = Self.key(word)
        keys.remove(key)
        words.removeAll { Self.key($0) == key }
    }

    /// key 是 `Self.key` 处理过的弹幕文字
    func blocks(key: String) -> Bool { !keys.isEmpty && keys.contains { key.contains($0) } }

    static func key(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .widthInsensitive], locale: Locale(identifier: "zh_CN"))
            .split(whereSeparator: { $0.isWhitespace }).joined()
    }
}
