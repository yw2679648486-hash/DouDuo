import Foundation

/// 本机记的喜好：看过的每一条是喜欢还是不喜欢，按分类、话题、作者攒起来，用来给没看过的打分。
///
/// 思路按抖音公开的「推荐优先级 = 行为概率 × 行为价值」简化：
/// - 看了多少只和「差不多长的视频」比（长视频看 30 秒和短视频看 30 秒不是一回事），比平时看得多才算喜欢；
/// - 点赞、收藏、关注这类动作比看完更有分量，「不感兴趣」最重；
/// - 同时记长期（两周减半）和刚刚（40 分钟减半）两份，以长期为主：多看一条只挪一点点，不会马上换口味；
/// - 同一类刚连着推了好几条时划走，多半是腻了，不当成不喜欢；
/// - 「喜不喜欢」和「想不想多看」分开记：喜欢但推得太多，只少推一点，不当成不喜欢。
/// 只存在本机，按账号分开，不上传。
struct DYTaste: Codable, Equatable {
    struct Stat: Codable, Equatable {
        var ls = 0.0, ln = 0.0
        var ss = 0.0, sn = 0.0
        var t: TimeInterval = 0
    }
    /// 以前喜欢的短视频：隔一阵拿去找相关的，免得老兴趣被忘掉
    struct Loved: Codable, Equatable { var id: String; var type: String; var t: TimeInterval }
    struct Creator: Codable, Equatable { var sec: String; var name: String }
    /// 亲口说过想多看 / 少看：-3（基本不推）到 3（多多推），两个月淡一半
    struct Want: Codable, Equatable { var v: Double; var t: TimeInterval }

    enum Action: String {
        case like, collect, comment, dislike
        /// 提问页里选的：喜欢 / 一般 / 不喜欢
        case good, soso, bad
        /// 行为价值
        var value: Double {
            switch self {
            case .like: 1.5
            case .collect: 2
            case .comment: 0.3
            case .dislike: -3
            case .good: 1.5
            case .soso: 0
            case .bad: -1.5
            }
        }
    }

    static let longHalf: TimeInterval = 14 * 86400
    static let shortHalf: TimeInterval = 40 * 60
    static let wantHalf: TimeInterval = 60 * 86400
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
    /// nil = 172 以前的记录，要重新从「喜欢」「收藏」里补一次
    private(set) var loved: [Loved]?
    /// 键和 stats 一样；nil = 173 以前的记录
    private(set) var wants: [String: Want]?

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
    mutating func watch(_ a: DYAweme, played: Double, finished: Bool, auto: Bool = false, tired: Bool = false, now: Date = Date()) -> Double? {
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
        learn(a, r, weight: auto ? Self.autoWeight : 1, now: now, tired: tired && r < 0)
        if r >= 0.7 { love(a, now) }
        return r
    }

    mutating func act(_ a: DYAweme, _ action: Action, now: Date = Date()) {
        guard a.live == nil else { return }
        learn(a, action.value, now: now)
        if action.value > 1 { remember(a); love(a, now) }
    }

    /// 不感兴趣，还说了是哪些：只扣选中的，别的不受牵连。没选就整条都扣
    mutating func reject(_ a: DYAweme, _ reasons: [DYDislikeReason], now: Date = Date()) {
        guard a.live == nil else { return }
        guard !reasons.isEmpty else { return act(a, .dislike, now: now) }
        let bad = Action.dislike.value, types = Self.categoryKeys(a)
        for r in reasons {
            switch r.kind {
            case .type:
                // 选了大类，这条视频的小类也算进去
                for k in types.drop(while: { $0 != r.key }) { add(k, bad, 2, now: now, short: true) }
                want(r.key, -6, floor: -3, now: now)
                loved?.removeAll { $0.type == r.key || r.key == types.first && $0.type == Self.typeKey(a) }
            case .topic:
                add(r.key, bad, 2, now: now, short: true)
                want(r.key, -6, floor: -3, now: now)
            case .often: if let k = Self.typeKey(a) { want(k, -2, now: now) }
            case .author: add(Self.creatorKey(a), bad, 2, now: now, short: true)
            case .poor: add(Self.creatorKey(a), bad / 2, 1, now: now, short: true)
            case .long: add(r.key, bad, 1, now: now, short: true)
            case .once: break
            }
        }
    }

    // MARK: 想多看 / 少看

    /// 在现在的基础上多推或少推几档；说「刚刚好」传 0，保持现在这样
    mutating func want(_ key: String, _ step: Double, floor: Double = -2.4, now: Date = Date()) {
        let old = wanted(key, now: now), v = min(3, max(old + step, min(old, floor)))
        var all = wants ?? [:]
        all[key] = abs(v) < 0.1 ? nil : Want(v: v, t: now.timeIntervalSince1970)
        if all.count > 200, let drop = all.keys.min(by: { all[$0]!.t < all[$1]!.t }) { all[drop] = nil }
        wants = all
    }

    func wanted(_ key: String, now: Date = Date()) -> Double {
        guard let w = wants?[key] else { return 0 }
        return w.v * exp2(-max(0, now.timeIntervalSince1970 - w.t) / Self.wantHalf)
    }

    /// 这一条：各级分类和话题加起来
    func wanted(_ a: DYAweme, now: Date = Date()) -> Double {
        guard wants?.isEmpty == false else { return 0 }
        let sum = (Self.categoryKeys(a) + Self.topicKeys(a)).reduce(0) { $0 + wanted($1, now: now) }
        return min(3, max(-3, sum))
    }

    /// 反悔了：不再特意多推少推，扣的分也还回来
    mutating func forgive(_ key: String, now: Date = Date()) {
        wants?[key] = nil
        if liking(of: key, now: now) < 0 { stats[key] = nil }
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
        // 列表是新的在前，倒着放进去，留下的是最近喜欢的
        for a in items.reversed() { love(a, now) }
        if loved == nil { loved = [] }
        seeded = items.count
    }

    /// 每种类型最多记 6 条，一种类型刷得再多也不会把别的挤掉
    private mutating func love(_ a: DYAweme, _ now: Date) {
        guard a.live == nil, a.images.isEmpty, a.isAd != true, a.duration > 0, a.duration <= 90, let type = Self.typeKey(a) else { return }
        var list = (loved ?? []).filter { $0.id != a.id }
        list.append(Loved(id: a.id, type: type, t: now.timeIntervalSince1970))
        if list.filter({ $0.type == type }).count > 6, let i = list.firstIndex(where: { $0.type == type }) { list.remove(at: i) }
        if list.count > 150 { list.removeFirst() }
        loved = list
    }

    private mutating func remember(_ a: DYAweme) {
        guard let uid = a.author.uid, !uid.isEmpty, let sec = a.author.secUid, !sec.isEmpty else { return }
        creators[uid] = Creator(sec: sec, name: a.author.name)
        if creators.count > 200 {
            let drop = creators.keys.min { evidence("a:" + $0) < evidence("a:" + $1) }
            if let drop { creators[drop] = nil }
        }
    }

    private mutating func learn(_ a: DYAweme, _ r: Double, weight: Double = 1, now: Date, short: Bool = true, tired: Bool = false) {
        let long = tired ? 0.3 : 1
        for k in Self.categoryKeys(a) + Self.topicKeys(a) { add(k, r, weight, now: now, short: short, long: long) }
        add(Self.creatorKey(a), r, weight, now: now, short: short, long: long)
        if stats.count > Self.keep + 100 { prune(now) }
    }

    private mutating func add(_ key: String?, _ r: Double, _ w: Double, now: Date, short: Bool, long: Double = 1) {
        guard let key else { return }
        var s = decayed(key, now)
        // 越近的越算数：长期大约看最近 60 次，刚刚大约看最近 10 次，不然看得多了口味就改不动了
        let wl = w * long, l = pow(0.985, wl), q = pow(0.9, w)
        s.ls = s.ls * l + r * wl; s.ln = s.ln * l + wl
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
    /// 打散、「我的喜好」按哪一级算：第二级（宠物猫），没有就第一级
    static func typeKey(_ a: DYAweme) -> String? {
        let k = categoryKeys(a)
        return k.count > 1 ? k[1] : k.first
    }
    static func topicKeys(_ a: DYAweme) -> [String] {
        Array(Set((a.hashtagNames ?? []).prefix(6).map { "#" + $0.lowercased() })).sorted()
    }
    /// 只有选过「太长了」才有记录
    static func lengthKey(_ a: DYAweme) -> String { "l:\(bucket(a.duration))" }
    static func creatorKey(_ a: DYAweme) -> String? { a.author.uid.flatMap { $0.isEmpty ? nil : "a:" + $0 } }

    /// 有多喜欢这一条：0 = 说不准，正 = 喜欢，负 = 不喜欢
    /// near：没怎么看过的大类，先按「喜欢这些的人多半也喜欢」来猜
    func score(_ a: DYAweme, near: Double = 0, now: Date = Date()) -> Double {
        0.9 * liking(a, now, \.ls, \.ln, trust: 1, near: near) + 0.3 * liking(a, now, \.ss, \.sn, trust: 1.5)
            + 0.4 * liking(of: Self.lengthKey(a), now: now)
    }

    /// 长期有多喜欢这一类（key 见 categoryKeys）
    func liking(of key: String, now: Date = Date()) -> Double {
        let s = decayed(key, now)
        return s.ls / (s.ln + 4)
    }

    /// 各个大类长期喜欢多少，用来推「相近的类型」
    func topLevel(now: Date = Date()) -> [String: Double] {
        var out: [String: Double] = [:]
        for k in stats.keys where k.hasPrefix("1:") { out[String(k.dropFirst(2))] = liking(of: k, now: now) }
        return out
    }

    private func liking(_ a: DYAweme, _ now: Date, _ sum: KeyPath<Stat, Double>, _ n: KeyPath<Stat, Double>, trust: Double, near: Double = 0) -> Double {
        // 分类从大到小：小分类看得少就先按大分类猜，看得多了以自己的为准
        var category = near
        for (i, k) in Self.categoryKeys(a).enumerated() {
            let s = decayed(k, now), prior = (i == 0 ? 8.0 : i == 1 ? 6.0 : 4.0) * trust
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
        guard let key = Self.typeKey(a) else { return .infinity }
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

    /// 导出用：大类、小类各喜欢多少、看过几条
    func summary(now: Date = Date()) -> [String: [Double]] {
        var out: [String: [Double]] = [:]
        for k in stats.keys where k.hasPrefix("1:") || k.hasPrefix("2:") {
            out[k] = [(liking(of: k, now: now) * 100).rounded() / 100, (decayed(k, now).ln * 10).rounded() / 10]
        }
        return out
    }

    /// 喜欢的作者（按喜欢程度），用来看看他们还发了什么
    func favoriteCreators(now: Date = Date()) -> [(uid: String, creator: Creator, value: Double)] {
        creators.compactMap { uid, c in
            let s = decayed("a:" + uid, now), v = s.ls / (s.ln + 1.5)
            return v >= 0.25 ? (uid, c, v) : nil
        }.sorted { ($0.value, $0.uid) > ($1.value, $1.uid) }
    }
}
