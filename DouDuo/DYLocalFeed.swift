import Foundation
import Observation

/// 推荐由谁来排
enum DYFeedSource: String, CaseIterable, Identifiable {
    /// 抖音网页给什么放什么（可以混短视频）
    case web
    /// 多拿几倍候选，在本机按喜好重新挑
    case local

    static let key = "douyin_feed_engine_v1"
    static let defaultSource = DYFeedSource.local
    static var current: DYFeedSource {
        UserDefaults.standard.string(forKey: key).flatMap(DYFeedSource.init(rawValue:)) ?? defaultSource
    }
    var id: String { rawValue }
    var title: String { self == .web ? "抖音网页" : "本地推荐" }
    var detail: String { self == .web ? "抖音给什么放什么" : "多拿一些候选，在手机上按你的喜好重新挑" }
}

/// 本地推荐：网页推荐、相关视频、关注的人、喜欢的作者各拿一批 → 按喜好打分 → 边挑边打散，隔几条放一条没看过的类型。
/// 喜好怎么记、怎么打分见 DYTaste。
@MainActor @Observable
final class DYLocalFeed: DYFeedPlanner {
    static let shared = DYLocalFeed()

    enum Origin: String { case web, related, follow, creator }
    private struct Meta { var origin: Origin; var seed = ""; var order = 0; var at: Date; var placed = false }

    /// 候选最多留多少条；挑一条大约要拿几条新的来比
    nonisolated static let poolKeep = 40
    nonisolated static let choices = 2.5
    /// 每 5 条里留 1 条给没怎么看过的类型
    nonisolated static let exploreEvery = 5
    /// 每 25 条里留 1 条给以前老是划走的类型：口味会变，不能划几次就再也看不到
    nonisolated static let retryEvery = 25
    /// 打分规则第几版：改了权重就加一，统计里才分得清改前改后
    nonisolated static let tuning = 1

    /// 本次各来源放了几条（设置里能看到）
    private(set) var shown: [Origin: Int] = [:]
    private(set) var explored = 0
    private(set) var taste = DYTaste()

    @ObservationIgnored private var scope: String?
    @ObservationIgnored private var meta: [String: Meta] = [:]
    /// 不是按分数挑的：explore 没看过的类型、retry 再试一次
    @ObservationIgnored private var kinds: [String: String] = [:]
    @ObservationIgnored private var badSeeds: Set<String> = []
    @ObservationIgnored private var owed = 20.0
    @ObservationIgnored private var changed = false
    @ObservationIgnored private var unsaved = 0
    @ObservationIgnored private var creatorStock: [DYAweme] = []
    @ObservationIgnored private var creatorAsked: Set<String> = []
    @ObservationIgnored private var creatorAfter = Date.distantPast
    @ObservationIgnored private var seedAfter = Date.distantPast
    @ObservationIgnored private var running = false
    // 统计：刚记的几条（划回来再看要改同一行）、还没划走就点了赞的、刚关注的人
    @ObservationIgnored private var recentRows: [(id: String, row: DYFeedRow)] = []
    @ObservationIgnored private var pending: [String: (score: Double, acts: [String])] = [:]
    @ObservationIgnored private var justFollowed: [String: Date] = [:]
    @ObservationIgnored private let store = DYFeedStatsStore()
    @ObservationIgnored private let directory: URL
    @ObservationIgnored private let account: () -> String

    init(directory: URL? = nil, account: @escaping () -> String = { UserDefaults.standard.string(forKey: "douduo_account_current_v1") ?? "" }) {
        self.directory = directory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("taste", isDirectory: true)
        self.account = account
    }

    // MARK: 存取（按账号分开）

    private func file(_ s: String) -> URL { directory.appendingPathComponent(s + ".json") }

    private func ensureScope() {
        let uid = account(), s = uid.isEmpty ? "guest" : uid.filter { $0.isLetter || $0.isNumber }
        guard s != scope else { return }
        save()
        scope = s
        taste = (try? Data(contentsOf: file(s))).flatMap { try? JSONDecoder().decode(DYTaste.self, from: $0) } ?? DYTaste()
        meta = [:]; kinds = [:]; recentRows = []; pending = [:]; justFollowed = [:]; badSeeds = []; creatorStock = []; creatorAsked = []
        creatorAfter = .distantPast; seedAfter = .distantPast
        owed = 20; changed = false; unsaved = 0; shown = [:]; explored = 0
    }

    func save() {
        guard unsaved > 0, let scope, let data = try? JSONEncoder().encode(taste) else { return }
        unsaved = 0
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: file(scope), options: .atomic)
    }

    private func noteChange(strong: Bool) {
        if strong { changed = true }
        unsaved += 1
        if unsaved >= 8 { save() }
    }

    /// 读一下喜好（设置页打开时先按当前账号载入）
    func load() { ensureScope() }

    func clear() {
        ensureScope()
        taste = DYTaste()
        unsaved = 1
        save()
        seedAfter = .distantPast
        changed = true
    }

    // MARK: 学（不管现在用哪种推荐都学，切过来就能用）

    /// feed：在推荐页看的才进统计，搜索、主页里点开的只学喜好
    func watched(_ a: DYAweme, played: Double, finished: Bool, auto: Bool = false, feed: Bool = false, now: Date = Date()) {
        ensureScope()
        let score = taste.score(a, now: now)
        guard let r = taste.watch(a, played: played, finished: finished, auto: auto, now: now) else { return }
        if feed { record(a, score: score, played: played, finished: finished, auto: auto, r: r, now: now) }
        // 比平时看得都多、或刚出来就划走：后面排好的重新挑
        noteChange(strong: abs(r) * (auto ? DYTaste.autoWeight : 1) >= 0.7)
        DYLiveModel.log("DDTASTE watch\(auto ? "(auto)" : "") \(a.id) \(String(format: "%.0f/%.0f", played, a.duration)) r=\(String(format: "%.2f", r)) \(a.categories?.joined(separator: "/") ?? "-")")
    }

    func act(_ a: DYAweme?, _ action: DYTaste.Action, played: Double = 0, now: Date = Date()) {
        guard let a else { return }
        ensureScope()
        let score = taste.score(a, now: now)
        taste.act(a, action, now: now)
        note(a.id, action.rawValue, score: score)
        // 标了不感兴趣马上就从列表里拿走，等不到划走那一步
        if action == .dislike { record(a, score: score, played: played, finished: false, r: nil, now: now) }
        if action == .dislike, let seed = meta[a.id]?.seed, !seed.isEmpty { badSeeds.insert(seed) }
        noteChange(strong: true)
        DYLiveModel.log("DDTASTE \(action.rawValue) \(a.id) \(a.categories?.joined(separator: "/") ?? "-")")
    }

    func followed(_ uid: String) {
        ensureScope()
        taste.follow(uid)
        justFollowed[uid] = Date()
        noteChange(strong: true)
    }

    // MARK: 统计

    private var rowsFile: URL { directory.appendingPathComponent((scope ?? "guest") + ".rows.jsonl") }

    private func note(_ id: String, _ act: String, score: Double) {
        if let i = recentRows.lastIndex(where: { $0.id == id }) {
            guard !recentRows[i].row.a.contains(act) else { return }
            recentRows[i].row.a.append(act)
            store.append(recentRows[i].row, to: rowsFile)
            return
        }
        if pending.count > 40 { pending = [:] }
        // 分数取第一次动作之前的：点了赞再打分就不是「猜」了
        var p = pending[id] ?? (score, [])
        if !p.acts.contains(act) { p.acts.append(act) }
        pending[id] = p
    }

    private func record(_ a: DYAweme, score: Double, played: Double, finished: Bool, auto: Bool = false, r: Double?, now: Date) {
        let early = pending.removeValue(forKey: a.id)
        var acts = early?.acts ?? []
        if let uid = a.author.uid, let at = justFollowed.removeValue(forKey: uid), now.timeIntervalSince(at) < 600 { acts.append("follow") }
        if let i = recentRows.lastIndex(where: { $0.id == a.id }) {
            var row = recentRows[i].row
            row.p = ((row.p + played) * 10).rounded() / 10
            row.f = row.f || finished
            row.x = row.x && auto
            row.r = [row.r, r].compactMap { $0 }.max()
            row.a += acts.filter { !row.a.contains($0) }
            recentRows[i].row = row
            store.append(row, to: rowsFile)
            return
        }
        // 上次退出时留下的几条，不知道当时是谁挑的，不记
        let mine = meta[a.id]?.placed == true
        guard mine || !active, a.live == nil, a.isAd != true, a.images.isEmpty, a.duration > 0 else { return }
        let from = mine ? (meta[a.id]?.origin ?? .web).rawValue : DYShortMix.shared.origin(a.id)
        func round2(_ v: Double) -> Double { (v * 100).rounded() / 100 }
        var row = DYFeedRow(t: Int(now.timeIntervalSince1970 * 1000), e: mine ? "local" : "web", o: from, k: mine ? kinds[a.id] : nil,
                            d: a.duration.rounded(), p: (played * 10).rounded() / 10, f: finished, r: r.map(round2), s: round2(early?.score ?? score))
        if let last = recentRows.last?.row.t, row.t <= last { row.t = last + 1 }
        row.c = Array((a.categories ?? []).prefix(3))
        row.h = Array((a.hashtagNames ?? []).prefix(6))
        row.u = Self.code(a.author.uid ?? "")
        row.a = acts
        row.m = DYShortMixLevel.current.perTen
        row.x = auto
        row.v = Self.tuning
        recentRows.append((a.id, row))
        if recentRows.count > 60 { recentRows.removeFirst() }
        store.append(row, to: rowsFile)
    }

    /// 作者编号加上本机随机数再打乱：同一个作者代号一样，但从代号看不出是谁
    private static func code(_ uid: String) -> String {
        guard !uid.isEmpty else { return "" }
        let key = "douduo_feed_stats_salt_v1", d = UserDefaults.standard
        let salt = d.string(forKey: key) ?? UUID().uuidString
        d.set(salt, forKey: key)
        var h: UInt64 = 14695981039346656037
        for b in (salt + uid).utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }
        return String(h, radix: 36)
    }

    func statRows() async -> [DYFeedRow] {
        ensureScope()
        return await store.rows(rowsFile)
    }

    func clearStats() {
        ensureScope()
        recentRows = []
        pending = [:]
        store.clear(rowsFile)
    }

    func exportStats() async -> URL? {
        ensureScope()
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd"
        return await store.export(rowsFile, build: Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "", day: f.string(from: Date()))
    }

    // MARK: 挑（DYFeedPlanner）

    var active: Bool { DYFeedSource.current == .local }
    /// 前面只排好 4 条：排太多，刚点的赞要十几条以后才起作用；太少又来不及预加载
    var ahead: Int { 4 }

    func needsMore(_ pool: Int) -> Bool { pool < 12 || owed > 0 }
    func fetched(_ n: Int) { owed = max(owed - Double(n), -10) }

    func takeChange() -> Bool {
        defer { changed = false }
        return changed
    }

    func placed(_ items: [DYAweme]) {
        owed = min(owed + Self.choices * Double(items.count), 40)
        for a in items {
            shown[meta[a.id]?.origin ?? .web, default: 0] += 1
            meta[a.id]?.placed = true
            if kinds[a.id] != nil { explored += 1 }
        }
    }

    /// 排好了又收回去重挑的，不算放过
    func unplaced(_ items: [DYAweme]) {
        owed -= Self.choices * Double(items.count)
        for a in items {
            shown[meta[a.id]?.origin ?? .web, default: 0] -= 1
            meta[a.id]?.placed = false
            if kinds.removeValue(forKey: a.id) != nil { explored -= 1 }
        }
    }

    func arrange(_ pool: [DYAweme], after existing: [DYAweme], count: Int, allow: @MainActor ([DYAweme]) -> [DYAweme]) -> [DYAweme] {
        arrange(pool, after: existing, count: count, now: Date(), level: .current, allow: allow)
    }

    /// 候选池重新排：最前面 count 条是挑好的，后面按分数排，分数太低的扔掉
    func arrange(_ pool: [DYAweme], after existing: [DYAweme], count: Int, now: Date, level: DYShortMixLevel,
                 seen: (String) -> Bool = DYFeedModel.isSeen, allow: @MainActor ([DYAweme]) -> [DYAweme]) -> [DYAweme] {
        ensureScope()
        var have = Set(existing.map(\.id))
        var list = pool.filter { have.insert($0.id).inserted }
        for (i, a) in list.filter({ meta[$0.id] == nil }).enumerated() { meta[a.id] = Meta(origin: .web, order: i, at: now) }
        for a in list { kinds[a.id] = nil }   // 上回挑中但没放出去的，重新算
        // 别处拿来的：每种在候选里留一点就够，其余先放着
        func room(_ o: Origin, _ cap: Int) -> Int { max(0, cap - list.filter { meta[$0.id]?.origin == o }.count) }
        func join(_ items: [(DYAweme, String)], _ o: Origin) {
            for (a, seed) in items where have.insert(a.id).inserted {
                meta[a.id] = Meta(origin: o, seed: seed, order: 0, at: now)
                list.append(a)
            }
        }
        let mix = DYShortMix.shared
        join(mix.drainRelated(room(.related, 10)), .related)
        join(mix.drainFollow(room(.follow, 6)).map { ($0, "") }, .follow)
        let k = min(room(.creator, 4), creatorStock.count)
        join(creatorStock.prefix(k).map { ($0, "") }, .creator)
        creatorStock.removeFirst(k)

        list = allow(list).filter { a in
            guard let m = meta[a.id] else { return true }
            if a.live != nil { return now.timeIntervalSince(m.at) < 300 }   // 直播过一会儿就下播了
            return !seen(a.id) && !(badSeeds.contains(m.seed) && !m.seed.isEmpty)
        }
        var rest = list.map { a in
            let liking = taste.score(a, now: now)
            return (item: a, liking: liking, base: base(a, liking, now: now, level: level))
        }
        // 明显不喜欢的不放（除非没别的可放了），留最新的几条，隔很久再试一次
        let disliked = rest.filter { $0.liking <= -0.5 }
        if rest.count - disliked.count >= count { rest.removeAll { $0.liking <= -0.5 } }
        var again = disliked.filter { $0.liking > -1.1 && $0.item.live == nil && $0.item.isAd != true && (level == .off || !isLong($0.item)) }.suffix(3)

        var recent = Array(existing.suffix(8)), picks: [DYAweme] = []
        while picks.count < count, !rest.isEmpty {
            let explore = (existing.count + picks.count + 1) % Self.exploreEvery == 0
            if (existing.count + picks.count + 1) % Self.retryEvery == 0, let c = again.popLast(),
               !recent.contains(where: { $0.categories?.first == c.item.categories?.first }) {
                rest.removeAll { $0.item.id == c.item.id }
                kinds[c.item.id] = "retry"
                picks.append(c.item)
                recent.append(c.item)
                continue
            }
            var best: (i: Int, score: Double)?
            if explore {
                for (i, c) in rest.enumerated() where isNew(c.item, c.liking, now: now, level: level) {
                    // 没看过的类型谈不上喜好，看大家喜不喜欢
                    let s = quality(c.item, now: now) * 3 + lengthBonus(c.item, level) + jitter(c.item.id) - repetition(c.item, recent, level)
                    if best == nil || s > best!.score { best = (i, s) }
                }
                if let best { kinds[rest[best.i].item.id] = "explore" }
            }
            if best == nil {
                for (i, c) in rest.enumerated() {
                    let s = c.base - repetition(c.item, recent, level)
                    if best == nil || s > best!.score { best = (i, s) }
                }
            }
            let a = rest.remove(at: best!.i).item
            picks.append(a)
            recent.append(a)
            if recent.count > 8 { recent.removeFirst() }
        }
        rest.sort { $0.base > $1.base }
        // 留一些没看过的类型，不然探索时没得挑
        let fresh = rest.filter { isNew($0.item, $0.liking, now: now, level: level) }.prefix(8).map(\.item.id)
        var left = Self.poolKeep - fresh.count
        let kept = rest.filter { c in
            if fresh.contains(c.item.id) { return true }
            left -= 1
            return left >= 0
        }
        let used = Set(picks.map(\.id)).union(kept.map(\.item.id))
        let out = picks + kept.map(\.item) + again.map(\.item).filter { !used.contains($0.id) }
        if meta.count > 600 {
            let live = Set(out.map(\.id)).union(existing.suffix(60).map(\.id))
            meta = meta.filter { live.contains($0.key) }
            kinds = kinds.filter { live.contains($0.key) }
        }
        if let a = picks.first {
            DYLiveModel.log("DDLOCAL pick=\(picks.count)/\(list.count) first=\(a.id) \(meta[a.id]?.origin.rawValue ?? "-") \(a.categories?.joined(separator: "/") ?? "-") owed=\(Int(owed))")
        }
        return out
    }

    /// 单看这一条值多少分
    private func base(_ a: DYAweme, _ liking: Double, now: Date, level: DYShortMixLevel) -> Double {
        let m = meta[a.id]
        var s = liking + quality(a, now: now) + lengthBonus(a, level) + jitter(a.id)
        switch m?.origin ?? .web {
        // 抖音自己排的先后也有参考价值
        case .web: s += 0.1 * max(0, 1 - Double(m?.order ?? 0) / 10)
        case .related: s += 0.1
        case .follow: s += 0.2
        case .creator: s += 0.1
        }
        if a.isAd == true { s -= 0.5 }
        if a.live != nil { s -= 0.2 }
        return s
    }

    /// 大家喜不喜欢、新不新，只占一点点
    private func quality(_ a: DYAweme, now: Date) -> Double {
        let digg = Double(max(a.stats.digg, 1))
        var q = 0.1 * min(max((log10(digg) - 4) / 2, -1), 1)
        // 收藏、转发多说明有用，不只是热闹
        q += 0.08 * min(Double(a.stats.collect + a.stats.share) / digg / 0.4, 1)
        if let t = a.publishedAt {
            let days = (now.timeIntervalSince1970 - t) / 86400
            q += days < 1 ? 0.1 : days < 7 ? 0.05 : 0
        }
        return q
    }

    private func isLong(_ a: DYAweme) -> Bool { a.live == nil && a.images.isEmpty && a.duration > 180 }

    private func lengthBonus(_ a: DYAweme, _ level: DYShortMixLevel) -> Double {
        let p = Double(level.perTen) / 10
        if isLong(a) { return -p }
        return a.live == nil && a.duration <= DYShortMix.maxSeconds ? p : 0
    }

    private func isNew(_ a: DYAweme, _ liking: Double, now: Date, level: DYShortMixLevel) -> Bool {
        a.live == nil && a.isAd != true && (level == .off || !isLong(a))
            && taste.familiarity(a, now: now) < 1.5 && liking > -0.2
    }

    /// 打散：和刚放过的太像就往后排
    private func repetition(_ a: DYAweme, _ recent: [DYAweme], _ level: DYShortMixLevel) -> Double {
        var p = 0.0
        if let uid = a.author.uid, recent.contains(where: { $0.author.uid == uid }) { p += 2 }
        let c = a.categories ?? []
        let last = Array(recent.suffix(3).reversed())
        for (i, b) in last.enumerated() {
            let d = b.categories ?? [], w = [1, 0.6, 0.3][i]
            if c.count > 1, d.count > 1, c[1] == d[1] { p += i == 0 ? 2 : 0.5 * w } else if let x = c.first, x == d.first { p += 0.2 * w }
            if let s = meta[a.id]?.seed, !s.isEmpty, s == meta[b.id]?.seed { p += 0.3 * w }
        }
        // 再喜欢，也不挨着放，8 条里同一类最多 3 条
        if c.count > 1, recent.suffix(7).filter({ ($0.categories?.count ?? 0) > 1 && $0.categories![1] == c[1] }).count >= 3 { p += 2 }
        if isLong(a), last.contains(where: isLong) { p += Double(level.perTen) / 10 }
        if a.live != nil || a.isAd == true, recent.contains(where: { $0.live != nil || $0.isAd == true }) { p += 1 }
        return p
    }

    /// 分数一样时别总按同一个顺序
    private func jitter(_ id: String) -> Double {
        var h: UInt32 = 2166136261
        for b in id.utf8 { h = (h ^ UInt32(b)) &* 16777619 }
        return Double(h % 1000) / 10000 - 0.05
    }

    // MARK: 备货

    /// 换条时调用：第一次先用「喜欢」「收藏」打底；之后隔一会儿看看喜欢的作者还发了什么
    func refill(_ bridge: DouyinBridge, now: Date = Date(), seen: (String) -> Bool = DYFeedModel.isSeen) async {
        guard active, !running else { return }
        running = true
        defer { running = false }
        ensureScope()
        let me = scope
        if taste.seeded == nil, now >= seedAfter {
            seedAfter = now.addingTimeInterval(600)
            var got: [DYAweme] = []
            if let p = try? await bridge.myList(.like, cursor: "0") {
                got += p.items
                if p.hasMore, let q = try? await bridge.myList(.like, cursor: p.cursor) { got += q.items }
            }
            if let p = try? await bridge.myList(.collect, cursor: "0") { got += p.items }
            ensureScope()
            guard me == scope else { return }
            if !got.isEmpty {
                taste.seed(got, now: now)
                noteChange(strong: true)
                save()
            }
            DYLiveModel.log("DDTASTE seed n=\(got.count) withCategory=\(got.filter { $0.categories?.isEmpty == false }.count)")
        }
        guard creatorStock.count < 3, now >= creatorAfter,
              let next = taste.favoriteCreators(now: now).first(where: { !creatorAsked.contains($0.uid) }) else { return }
        creatorAsked.insert(next.uid)
        creatorAfter = now.addingTimeInterval(90)
        do {
            let page = try await bridge.userPosts(next.creator.sec, cursor: "0")
            ensureScope()
            guard me == scope else { return }
            let good = page.items.filter { DYShortMix.isShort($0) && !seen($0.id) }.prefix(3)
            creatorStock += good
            DYLiveModel.log("DDLOCAL creator n=\(page.items.count) take=\(good.count)")
        } catch {
            creatorAfter = now.addingTimeInterval(600)
            DYLiveModel.log("DDLOCAL creator fail \(error.localizedDescription)")
        }
    }

    // MARK: 给设置页看的

    var status: String {
        let parts: [(String, Int)] = [("网页", shown[.web] ?? 0), ("相关", shown[.related] ?? 0), ("关注", shown[.follow] ?? 0), ("喜欢的作者", shown[.creator] ?? 0)]
        guard parts.contains(where: { $0.1 > 0 }) else { return "" }
        return "本次放了" + parts.map { "\($0.0) \($0.1)" }.joined(separator: "、") + "，其中探索 \(explored)"
    }
    var learned: String {
        if taste.watched == 0, taste.seeded == nil { return "还没开始了解你" }
        return "学了 \(taste.watched) 条观看" + (taste.seeded.map { $0 > 0 ? "、\($0) 条喜欢和收藏" : "" } ?? "")
    }
}
