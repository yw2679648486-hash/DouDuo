import Foundation

/// 本机记的喜好：看过的每一条是喜欢还是不喜欢，按分类、话题、作者攒起来，用来给没看过的打分。
///
/// 思路按抖音公开的「推荐优先级 = 行为概率 × 行为价值」简化：
/// - 看了多少只和「差不多长的视频」比（长视频看 30 秒和短视频看 30 秒不是一回事），比平时看得多才算喜欢；
/// - 点赞、收藏、关注这类动作比看完更有分量，「不感兴趣」最重；
/// - 同时记长期（两周减半）和刚刚（40 分钟减半）两份，刚看的马上起作用，偶尔看一条不会改掉长期口味。
/// 只存在本机，按账号分开，不上传。
struct DYTaste: Codable, Equatable {
    struct Stat: Codable, Equatable {
        var ls = 0.0, ln = 0.0
        var ss = 0.0, sn = 0.0
        var t: TimeInterval = 0
    }
    struct Creator: Codable, Equatable { var sec: String; var name: String }

    enum Action: String {
        case like, collect, comment, dislike
        /// 行为价值
        var value: Double {
            switch self {
            case .like: 1.5
            case .collect: 2
            case .comment: 0.5
            case .dislike: -3
            }
        }
    }

    static let longHalf: TimeInterval = 14 * 86400
    static let shortHalf: TimeInterval = 40 * 60
    static let keep = 900
    /// 播完自动连播切走的：没有动手选，喜好只按七成调
    static let autoWeight = 0.7

    private(set) var stats: [String: Stat] = [:]
    private(set) var creators: [String: Creator] = [:]
    /// 每种长度最近看了几成
    private(set) var fractions: [[Double]] = DYTaste.usual
    /// 学过多少条观看
    private(set) var watched = 0
    /// 从「喜欢」「收藏」里打底用了几条；nil = 还没打底
    private(set) var seeded: Int?

    /// 还不了解这个人时，各种长度的视频一般看几成
    private static let usual: [[Double]] = [
        [0.1, 0.2, 0.4, 0.6, 0.9, 1, 1, 1.3, 2],
        [0.06, 0.12, 0.25, 0.45, 0.7, 1, 1, 1.2],
        [0.04, 0.08, 0.15, 0.3, 0.5, 0.8, 1, 1],
        [0.02, 0.05, 0.1, 0.2, 0.35, 0.6, 1],
        [0.003, 0.01, 0.03, 0.08, 0.2, 0.5]]

    static func bucket(_ seconds: Double) -> Int {
        seconds <= 15 ? 0 : seconds <= 30 ? 1 : seconds <= 60 ? 2 : seconds <= 180 ? 3 : 4
    }

    // MARK: 学

    /// 从一条视频离开。返回 -1（比平时划走得都快）到 1（比平时看得都多）；不该算的返回 nil
    @discardableResult
    mutating func watch(_ a: DYAweme, played: Double, finished: Bool, auto: Bool = false, now: Date = Date()) -> Double? {
        guard a.live == nil, a.isAd != true, a.images.isEmpty, a.duration > 0, played.isFinite, played >= 0.3 else { return nil }
        var part = min(played / a.duration, 2)
        if finished { part = max(part, 1) }
        let b = Self.bucket(a.duration)
        let past = fractions[b]
        // 差不多的算平手：开着自动连播时条条都放完，那就谁也不加分
        let below = past.filter { $0 < part - 0.03 }.count
        let same = past.filter { abs($0 - part) <= 0.03 }.count
        let r = 2 * (Double(below) + Double(same) / 2) / Double(max(past.count, 1)) - 1
        fractions[b].append(part)
        if fractions[b].count > 40 { fractions[b].removeFirst() }
        watched += 1
        learn(a, r, weight: auto ? Self.autoWeight : 1, now: now)
        return r
    }

    mutating func act(_ a: DYAweme, _ action: Action, now: Date = Date()) {
        guard a.live == nil else { return }
        learn(a, action.value, now: now)
        if action.value > 1 { remember(a) }
    }

    /// 关注的是人，不代表某一条的内容
    mutating func follow(_ uid: String, now: Date = Date()) {
        guard !uid.isEmpty else { return }
        add("a:" + uid, 2, 1, now: now, short: true)
    }

    /// 用账号里已有的「喜欢」「收藏」打底：只算长期口味
    mutating func seed(_ items: [DYAweme], now: Date = Date()) {
        for a in items where a.live == nil {
            learn(a, 1, weight: 0.5, now: now, short: false)
            remember(a)
        }
        seeded = (seeded ?? 0) + items.count
    }

    private mutating func remember(_ a: DYAweme) {
        guard let uid = a.author.uid, !uid.isEmpty, let sec = a.author.secUid, !sec.isEmpty else { return }
        creators[uid] = Creator(sec: sec, name: a.author.name)
        if creators.count > 200 {
            let drop = creators.keys.min { evidence("a:" + $0) < evidence("a:" + $1) }
            if let drop { creators[drop] = nil }
        }
    }

    private mutating func learn(_ a: DYAweme, _ r: Double, weight: Double = 1, now: Date, short: Bool = true) {
        for k in Self.categoryKeys(a) + Self.topicKeys(a) { add(k, r, weight, now: now, short: short) }
        add(Self.creatorKey(a), r, weight, now: now, short: short)
        if stats.count > Self.keep + 100 { prune(now) }
    }

    private mutating func add(_ key: String?, _ r: Double, _ w: Double, now: Date, short: Bool) {
        guard let key else { return }
        var s = decayed(key, now)
        // 越近的越算数：长期大约看最近 30 次，刚刚大约看最近 6 次，不然看得多了口味就改不动了
        let l = pow(0.97, w), q = pow(0.84, w)
        s.ls = s.ls * l + r * w; s.ln = s.ln * l + w
        if short { s.ss = s.ss * q + r * w; s.sn = s.sn * q + w }
        stats[key] = s
    }

    private func decayed(_ key: String, _ now: Date) -> Stat {
        let t = now.timeIntervalSince1970
        guard var s = stats[key] else { return Stat(t: t) }
        let gap = max(0, t - s.t)
        let l = exp2(-gap / Self.longHalf), q = exp2(-gap / Self.shortHalf)
        s.ls *= l; s.ln *= l; s.ss *= q; s.sn *= q; s.t = max(s.t, t)
        return s
    }

    private func evidence(_ key: String) -> Double { stats[key]?.ln ?? 0 }

    /// 太久没碰到的话题、作者先忘掉
    private mutating func prune(_ now: Date) {
        let kept = stats.keys.map { ($0, decayed($0, now).ln) }.sorted { $0.1 > $1.1 }.prefix(Self.keep)
        stats = Dictionary(uniqueKeysWithValues: kept.map { ($0.0, stats[$0.0]!) })
    }

    // MARK: 打分

    static func categoryKeys(_ a: DYAweme) -> [String] {
        (a.categories ?? []).prefix(3).enumerated().map { "\($0.offset + 1):\($0.element)" }
    }
    static func topicKeys(_ a: DYAweme) -> [String] {
        Array(Set((a.hashtagNames ?? []).prefix(6).map { "#" + $0.lowercased() })).sorted()
    }
    static func creatorKey(_ a: DYAweme) -> String? { a.author.uid.flatMap { $0.isEmpty ? nil : "a:" + $0 } }

    /// 有多喜欢这一条：0 = 说不准，正 = 喜欢，负 = 不喜欢
    func score(_ a: DYAweme, now: Date = Date()) -> Double {
        0.6 * liking(a, now, \.ls, \.ln, trust: 1) + 0.6 * liking(a, now, \.ss, \.sn, trust: 0.5)
    }

    private func liking(_ a: DYAweme, _ now: Date, _ sum: KeyPath<Stat, Double>, _ n: KeyPath<Stat, Double>, trust: Double) -> Double {
        // 分类从大到小：小分类看得少就先按大分类猜，看得多了以自己的为准
        var category = 0.0
        for (i, k) in Self.categoryKeys(a).enumerated() {
            let s = decayed(k, now), prior = (i == 0 ? 4.0 : i == 1 ? 3.0 : 2.0) * trust
            category = (s[keyPath: sum] + prior * category) / (s[keyPath: n] + prior)
        }
        let topics = Self.topicKeys(a).map { decayed($0, now) }.filter { $0[keyPath: n] >= 0.3 }
            .map { $0[keyPath: sum] / ($0[keyPath: n] + 2 * trust) }
        let topic = topics.isEmpty ? 0 : topics.reduce(0, +) / Double(topics.count)
        let c = Self.creatorKey(a).map { decayed($0, now) } ?? Stat()
        return category + 0.4 * topic + 0.5 * c[keyPath: sum] / (c[keyPath: n] + 1.5 * trust)
    }

    /// 这类内容见过多少（两周内）：见得少的留给「探索」
    func familiarity(_ a: DYAweme, now: Date = Date()) -> Double {
        let keys = Self.categoryKeys(a)
        guard let key = keys.count > 1 ? keys[1] : keys.first else { return .infinity }
        return decayed(key, now).ln
    }

    struct Entry: Identifiable, Equatable { let name: String; let value: Double; let count: Int; var id: String { name } }

    /// 给「我的喜好」页看的：二级分类里最喜欢 / 最不喜欢的
    func ranking(_ prefix: String = "2:", now: Date = Date()) -> [Entry] {
        stats.keys.filter { $0.hasPrefix(prefix) }.compactMap { k in
            let s = decayed(k, now)
            guard s.ln >= 1 else { return nil }
            return Entry(name: String(k.dropFirst(prefix.count)), value: s.ls / (s.ln + 3), count: Int(s.ln.rounded()))
        }.sorted { ($0.value, $0.name) > ($1.value, $1.name) }
    }

    /// 喜欢的作者（按喜欢程度），用来看看他们还发了什么
    func favoriteCreators(now: Date = Date()) -> [(uid: String, creator: Creator, value: Double)] {
        creators.compactMap { uid, c in
            let s = decayed("a:" + uid, now), v = s.ls / (s.ln + 1.5)
            return v >= 0.25 ? (uid, c, v) : nil
        }.sorted { ($0.value, $0.uid) > ($1.value, $1.uid) }
    }
}
