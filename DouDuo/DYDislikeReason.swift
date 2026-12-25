import Foundation

/// 点「不感兴趣」后能选的：具体是哪种内容，或者别的原因。可以选好几个
struct DYDislikeReason: Identifiable, Hashable {
    enum Kind: String { case type, topic, often, author, poor, long, once }
    let kind: Kind
    /// 喜好里对应的键（见 DYTaste.categoryKeys 等）
    let key: String
    let title: String
    var id: String { kind.rawValue + key }

    /// 写进统计的名字：类型和话题记原名，作者不记是谁
    var label: String { kind == .type || kind == .topic ? key : kind.rawValue }
    static func name(_ label: String) -> String {
        switch Kind(rawValue: label) {
        case .often: "推得太多"
        case .author: "不想看这个作者"
        case .poor: "质量差、标题党"
        case .long: "太长"
        case .once: "只是不喜欢那一条"
        default: label.hasPrefix("#") ? label : String(label.dropFirst(2))
        }
    }
    /// 说的是内容本身或推得太多：和它一起找来的也不要了
    var isAboutContent: Bool { kind == .type || kind == .topic || kind == .often }

    /// 内容类型，从大到小
    static func types(_ a: DYAweme) -> [DYDislikeReason] {
        // 图文：先列这一种，再列所有图文，最后是连视频一起算的大类
        if a.isPicture {
            let l = DYPicture.labels(a)
            var out: [DYDislikeReason] = [l.form, l.subject].compactMap { $0 }.map { .init(kind: .type, key: "p:" + $0, title: $0) }
            out.append(.init(kind: .type, key: DYPicture.all, title: "所有图文"))
            if let top = l.top { out.append(.init(kind: .type, key: "1:" + top, title: top + "（视频也算）")) }
            return out
        }
        let keys = DYTaste.categoryKeys(a)
        var used: Set<String> = []
        return keys.enumerated().compactMap { i, key in
            let name = String(key.dropFirst(2))
            guard !name.isEmpty, used.insert(name).inserted else { return nil }
            return DYDislikeReason(kind: .type, key: key, title: i == 0 && keys.count > 1 ? "所有" + name : name)
        }
    }
    static func topics(_ a: DYAweme) -> [DYDislikeReason] {
        var used = Set(DYTaste.categoryKeys(a).map { $0.dropFirst(2).lowercased() })
        return (a.hashtagNames ?? []).prefix(6).compactMap { name in
            guard !name.isEmpty, used.insert(name.lowercased()).inserted else { return nil }
            return DYDislikeReason(kind: .topic, key: "#" + name.lowercased(), title: "#" + name)
        }
    }
    static func others(_ a: DYAweme) -> [DYDislikeReason] {
        var out: [DYDislikeReason] = []
        if DYTaste.typeKey(a) != nil { out.append(.init(kind: .often, key: "", title: "推得太多，看腻了")) }
        if DYTaste.creatorKey(a) != nil { out.append(.init(kind: .author, key: "", title: "不想看这个作者")) }
        out.append(.init(kind: .poor, key: "", title: "质量差、标题党"))
        if a.images.isEmpty, a.duration > 60 { out.append(.init(kind: .long, key: DYTaste.lengthKey(a), title: "太长了")) }
        out.append(.init(kind: .once, key: "", title: "只是不喜欢这一条"))
        return out
    }

    /// 「只是这一条」和别的不能同时选
    static func toggle(_ r: DYDislikeReason, in picks: [DYDislikeReason]) -> [DYDislikeReason] {
        if picks.contains(r) { return picks.filter { $0 != r } }
        return r.kind == .once ? [r] : picks.filter { $0.kind != .once } + [r]
    }
}
