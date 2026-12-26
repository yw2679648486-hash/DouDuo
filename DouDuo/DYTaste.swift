import Foundation

/// 本机记的喜好：看过的每一条是喜欢还是不喜欢，按分类、话题、作者攒起来，用来给没看过的打分。
///
/// 思路按抖音公开的「推荐优先级 = 行为概率 × 行为价值」简化：
/// - 看了多少只和「差不多长的视频」比（长视频看 30 秒和短视频看 30 秒不是一回事），比平时看得多才算喜欢；
/// - 点赞、收藏、关注这类动作比看完更有分量，「不感兴趣」最重；
/// - 同时记长期（两周减半）和刚刚（40 分钟减半）两份，以长期为主：多看一条只挪一点点，不会马上换口味；
/// - 同一类刚连着推了好几条时划走，多半是腻了，不当成不喜欢；
/// - 「喜不喜欢」和「想不想多看」分开记：喜欢但推得太多，只少推一点，不当成不喜欢；
/// - 图文按内容（动漫、萌宠…）和形式（梗图、壁纸…）分开记，和同一大类的视频互相参考一点（见 DYPicture）。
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
    /// 旧版本的 fractions 混有连播记录。首次学视频时只重建比较基线，保留其余喜好。
    private(set) var autoFractions: [[Double]]?
    /// 最近的图文看得多仔细（DYPicture.part）；nil = 还没看过图文
    private(set) var looks: [Double]?
    /// 「喜欢」「收藏」里的图文补学过没有：173 以前没分类型
    private(set) var pictured: Bool?
    /// 学过多少条观看
    private(set) var watched = 0
    /// 从「喜欢」「收藏」里打底用了几条；nil = 还没打底
    private(set) var seeded: Int?
    /// nil = 172 以前的记录，要重新从「喜欢」「收藏」里补一次
    private(set) var loved: [Loved]?
    /// 键和 stats 一样；nil = 173 以前的记录
    private(set) var wants: [String: Want]?
    /// 最近点过「不感兴趣」的类型、话题、作者和时间：只用来不给「优先竖屏短视频」的加分，不影响能不能推。175 起
    private(set) var turned: [String: TimeInterval]?

    /// 还不了解这个人时，各种长度的视频一般看几成
    private static let usual: [[Double]] = [
        [0.1, 0.2, 0.4, 0.6, 0.9, 1, 1, 1.3, 2],
        [0.06, 0.12, 0.25, 0.45, 0.7, 1, 1, 1.2],
        [0.04, 0.08, 0.15, 0.3, 0.5, 0.8, 1, 1],
        [0.02, 0.05, 0.1, 0.2, 0.35, 0.6, 1],
        [0.003, 0.01, 0.03, 0.08, 0.2, 0.5]]

    private static let usualLooks = [0.1, 0.15, 0.25, 0.35, 0.5, 0.65, 0.8, 1, 1.2, 1.4]

    static func bucket(_ seconds: Double) -> Int {
        seconds <= 15 ? 0 : seconds <= 30 ? 1 : seconds <= 60 ? 2 : seconds <= 180 ? 3 : 4
    }

    // MARK: 学

    /// 从一条视频离开。返回 -1（比平时划走得都快）到 1（比平时看得都多）；不该算的返回 nil
    @discardableResult
    mutating func watch(_ a: DYAweme, played: Double, finished: Bool, auto: Bool = false, tired: Bool = false, pages: Int = 1, now: Date = Date()) -> Double? {
        if a.isPicture { return look(a, played, pages: pages, auto: auto, tired: tired, now: now) }
        guard a.live == nil, a.isAd != true, a.images.isEmpty, a.duration > 0, played.isFinite, played >= 0.3 else { return nil }
        var part = min(played / a.duration, 2)
        // 结束标记只能补偿微小的计时误差。到达片尾但只记录到很少播放量时，不猜测意图。
        if finished && part < 0.2 { return nil }
        if finished && part >= 0.95 { part = max(part, 1) }
        let b = Self.bucket(a.duration)
        if autoFractions?.count != Self.usual.count || fractions.count != Self.usual.count {
            fractions = Self.usual
            autoFractions = Self.usual
        }
        let past = auto ? (autoFractions?[b] ?? Self.usual[b]) : fractions[b]
        // 差不多的算平手：开着自动连播时条条都放完，那就谁也不加分
        let below = past.filter { $0 < part - 0.03 }.count
        let same = past.filter { abs($0 - part) <= 0.03 }.count
        let rank = 2 * (Double(below) + Double(same) / 2) / Double(max(past.count, 1)) - 1
        // 短暂停留不足以推断偏好。主动点赞、收藏等行为仍由 act 独立处理。
        let brief = !finished && played <= 4 && part <= 0.2
        let r = brief ? min(0, rank) : rank
        let next = Array((past + [part]).suffix(40))
        if auto { autoFractions?[b] = next } else { fractions[b] = next }
        watched += 1
        // 一次长看只是线索。随同类样本积累逐步恢复权重；主动操作仍走 act。
        let seen = Self.typeKey(a).map { decayed($0, now).ln } ?? 0
        let ramp = min(1, (part >= 1.8 && !auto ? 0.55 : 0.32) + 0.18 * seen)
        let weight = (auto ? Self.autoWeight : 1) * (r > 0 ? ramp : 1)
        learn(a, r, weight: weight, now: now, tired: tired && r < 0)
        if !auto && r >= 0.7 && seen >= 1.5 { love(a, now) }
        return r
    }

    /// 看完一条图文。和最近看的图文比，也看它本身看得仔不仔细：不然不爱看图文的人也永远有一半算「喜欢」
    private mutating func look(_ a: DYAweme, _ seconds: Double, pages: Int, auto: Bool, tired: Bool, now: Date) -> Double? {
        guard a.isAd != true, seconds.isFinite, seconds >= 0.3 else { return nil }
        let part = DYPicture.part(seconds: seconds, seen: pages, total: a.images.count), past = looks ?? Self.usualLooks
        let below = past.filter { $0 < part - 0.03 }.count, same = past.filter { abs($0 - part) <= 0.03 }.count
        let rank = 2 * (Double(below) + Double(same) / 2) / Double(past.count) - 1
        let plain = max(-1, min(1, 2 * part - 1)), r = 0.7 * rank + 0.3 * plain
        if !auto { looks = Array((past + [part]).suffix(40)) }
        watched += 1
        // 自动翻页的浏览深度并非用户主动选择，不让它抬高手动浏览基线。
        let w = auto ? 0.15 : 1.0
        learn(a, r, weight: w, now: now, tired: tired && r < 0, overall: 0)
        // 自动连播会把每张都翻完，不能当成爱看图文
        add(DYPicture.all, auto ? min(plain, 0.2) : plain, w, now: now, short: true)
        if !auto && r >= 0.6 { love(a, now) }
        return r
    }

    mutating func act(_ a: DYAweme, _ action: Action, now: Date = Date()) {
        guard a.live == nil else { return }
        learn(a, action.value, now: now)
        if action.value > 1 {
            remember(a); love(a, now)
            // 又喜欢上了：之前那次「不感兴趣」不再算
            for k in Self.matchKeys(a) { turned?[k] = nil }
        }
        if action == .dislike { turnAway([Self.typeKey(a) ?? "", Self.creatorKey(a) ?? ""] + (Self.typeKey(a) == nil ? Self.topicKeys(a) : []), now) }
    }

    /// 不感兴趣，还说了是哪些：只扣选中的，别的不受牵连。没选就整条都扣
    mutating func reject(_ a: DYAweme, _ reasons: [DYDislikeReason], now: Date = Date()) {
        guard a.live == nil else { return }
        guard !reasons.isEmpty else { return act(a, .dislike, now: now) }
        let bad = Action.dislike.value, types = Self.categoryKeys(a)
        for r in reasons {
            switch r.kind {
            case .type, .topic: turnAway([r.key], now)
            case .often: turnAway([Self.typeKey(a) ?? ""], now)
            case .author, .poor: turnAway([Self.creatorKey(a) ?? ""], now)
            case .long, .once: break
            }
            switch r.kind {
            case .type:
                // 选了大类，这条视频的小类也算进去
                for k in a.isPicture ? [r.key] : Array(types.drop(while: { $0 != r.key })) { add(k, bad, 2, now: now, short: true) }
                want(r.key, -6, floor: -3, now: now)
                loved?.removeAll { $0.type == r.key || r.key == types.first && $0.type == Self.typeKey(a) || r.key == DYPicture.all && $0.type.hasPrefix("p:") }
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

    /// 一次「不感兴趣」管 14 天，到期就恢复，免得点一次就永远压着整类
    static let turnedKeep: TimeInterval = 14 * 86400

    private mutating func turnAway(_ keys: [String], _ now: Date) {
        var all = turned ?? [:]
        for k in keys where !k.isEmpty { all[k] = now.timeIntervalSince1970 }
        if all.count > 80 { all = Dictionary(uniqueKeysWithValues: all.sorted { ($0.value, $0.key) > ($1.value, $1.key) }.prefix(80).map { ($0.key, $0.value) }) }
        turned = all.isEmpty ? nil : all
    }

    private static func matchKeys(_ a: DYAweme) -> [String] { categoryKeys(a) + topicKeys(a) + [creatorKey(a)].compactMap { $0 } }

    /// 最近对这一类、这个话题或这个作者点过「不感兴趣」
    func turnedAway(_ a: DYAweme, now: Date = Date()) -> Bool {
        guard let turned, !turned.isEmpty else { return false }
        return Self.matchKeys(a).contains { k in turned[k].map { now.timeIntervalSince1970 - $0 < Self.turnedKeep } ?? false }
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
        turned?[key] = nil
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
        pictured = true
    }

    /// 173 以前打过底的：只把里面的图文再学一遍，这回分清类型
    mutating func seedPictures(_ items: [DYAweme], now: Date = Date()) {
        for a in items where a.isPicture { learn(a, 1, weight: 0.5, now: now, short: false) }
        for a in items.reversed() where a.isPicture { love(a, now) }
        pictured = true
    }

    /// 每种类型最多记 6 条，一种类型刷得再多也不会把别的挤掉
    private mutating func love(_ a: DYAweme, _ now: Date) {
        guard a.live == nil, a.isAd != true, a.isPicture || a.duration > 0 && a.duration <= 90, let type = Self.typeKey(a) else { return }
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

    private mutating func learn(_ a: DYAweme, _ r: Double, weight: Double = 1, now: Date, short: Bool = true, tired: Bool = false, overall: Double = 0.4) {
        let long = tired ? 0.3 : 1
        for k in Self.categoryKeys(a) + Self.topicKeys(a) {
            // 图文：大类和视频共用，只算一半；「所有图文」另算
            let share = !a.isPicture ? 1 : k == DYPicture.all ? overall : k.hasPrefix("1:") ? 0.5 : 1
            if share > 0 { add(k, r, weight * share, now: now, short: short, long: long) }
        }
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
        if a.isPicture {
            let l = DYPicture.labels(a)
            var out = [l.top.map { "1:" + $0 }, DYPicture.all, l.subject.map { "p:" + $0 }, l.form.map { "p:" + $0 }].compactMap { $0 }
            if l.main == DYPicture.other { out.append("p:" + l.main) }
            return out
        }
        return (a.categories ?? []).prefix(3).enumerated().map { "\($0.offset + 1):\($0.element)" }
    }
    /// 大类：图文没有分类时按认出来的内容算
    static func topName(_ a: DYAweme) -> String? { a.isPicture ? DYPicture.labels(a).top : a.categories?.first }
    /// 打散、「我的喜好」按哪一级算：第二级（宠物猫），没有就第一级；图文按它归的那一种（梗图、动漫图）
    static func typeKey(_ a: DYAweme) -> String? {
        if a.isPicture { return "p:" + DYPicture.labels(a).main }
        let k = categoryKeys(a)
        return k.count > 1 ? k[1] : k.first
    }
    static func topicKeys(_ a: DYAweme) -> [String] {
        Array(Set((a.hashtagNames ?? []).prefix(6).map { "#" + $0.lowercased() })).sorted()
    }
    /// 只有选过「太长了」才有记录
    static func lengthKey(_ a: DYAweme) -> String { a.isPicture ? "l:p" : "l:\(bucket(a.duration))" }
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
        if a.isPicture { category = picture(a, now, sum, n, trust: trust, near: near) } else { for (i, k) in Self.categoryKeys(a).enumerated() {
            let s = decayed(k, now), prior = (i == 0 ? 8.0 : i == 1 ? 6.0 : 4.0) * trust
            category = (s[keyPath: sum] + prior * category) / (s[keyPath: n] + prior)
        } }
        let topics = Self.topicKeys(a).map { decayed($0, now) }.filter { $0[keyPath: n] >= 0.3 }
            .map { $0[keyPath: sum] / ($0[keyPath: n] + 2 * trust) }
        let topic = topics.isEmpty ? 0 : topics.reduce(0, +) / Double(topics.count)
        let c = Self.creatorKey(a).map { decayed($0, now) } ?? Stat()
        return category + 0.4 * topic + 0.5 * c[keyPath: sum] / (c[keyPath: n] + 1.5 * trust)
    }

    /// 图文：先按同一大类的视频和「爱不爱看图文」来猜，内容和形式各自看得多了以自己的为准
    private func picture(_ a: DYAweme, _ now: Date, _ sum: KeyPath<Stat, Double>, _ n: KeyPath<Stat, Double>, trust: Double, near: Double) -> Double {
        let keys = Self.categoryKeys(a)
        func value(_ k: String, _ prior: Double, _ strength: Double) -> (v: Double, n: Double) {
            let s = decayed(k, now), p = strength * trust
            return ((s[keyPath: sum] + p * prior) / (s[keyPath: n] + p), s[keyPath: n])
        }
        let top = keys.first { $0.hasPrefix("1:") }.map { value($0, near, 8).v } ?? near
        let guess = 0.6 * top + 0.4 * value(DYPicture.all, 0, 6).v
        let own = keys.filter { $0.hasPrefix("p:") && $0 != DYPicture.all }.map { value($0, guess, 4) }
        guard !own.isEmpty else { return guess }
        return own.reduce(0) { $0 + $1.v * ($1.n + 1) } / own.reduce(0) { $0 + $1.n + 1 }
    }

    // 只取具体内容、形式和话题的反馈。喜欢图文整体，不代表喜欢每种图。
    func pictureMatch(_ a: DYAweme, now: Date) -> Double {
        let keys = Self.categoryKeys(a).filter { $0.hasPrefix("p:") && $0 != DYPicture.all && $0 != "p:" + DYPicture.other }
        let values = keys.map { liking(of: $0, now: now) }
        let topics = Self.topicKeys(a).map { liking(of: $0, now: now) }
        let subject = values.reduce(0, +) / Double(max(1, values.count))
        let topic = topics.reduce(0, +) / Double(max(1, topics.count))
        return max(-1, min(1, subject + 0.4 * topic))
    }

    /// 有多想看某一种图文，用来决定去搜什么
    func interest(_ kind: DYPicture.Kind, now: Date = Date()) -> (value: Double, seen: Double) {
        let key = "p:" + kind.name, s = decayed(key, now)
        let guess = kind.tops.map { 0.6 * liking(of: "1:" + $0, now: now) }.max() ?? 0
        return ((s.ls + 4 * guess) / (s.ln + 4) + 0.15 * wanted(key, now: now), s.ln)
    }

    /// 喜欢的话题里，哪些说的是这种内容（芙莉莲 → 动漫图），最喜欢的在前
    func topics(of kind: DYPicture.Kind, now: Date = Date()) -> [String] {
        stats.keys.filter { $0.hasPrefix("#") && (stats[$0]?.ln ?? 0) >= 1.5 }
            .map { (name: String($0.dropFirst()), v: liking(of: $0, now: now) + 0.1 * wanted($0, now: now)) }
            .filter { $0.v >= 0.15 && DYPicture.subject(ofTopic: $0.name) == kind.name }
            .sorted { ($0.v, $0.name) > ($1.v, $1.name) }.map(\.name)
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
        for k in stats.keys where k.hasPrefix("1:") || k.hasPrefix("2:") || k.hasPrefix("p:") {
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
