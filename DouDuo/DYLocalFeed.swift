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

/// 「优先竖屏短视频」：只给本地推荐里 90 秒以内的竖屏视频加一点分，默认关。
/// 和「短视频优先」「固定 70% 竖屏」各管各的；不会为它多拉页。
enum DYTallShort {
    static let key = "douyin_tall_short_v1"
    static var isOn: Bool { UserDefaults.standard.bool(forKey: key) }
    static let detail = "本地推荐里，90 秒内的竖屏视频往前排一点；不喜欢的类型不加"
    static let maxSeconds = 90.0
    /// 平常的位子最多加多少；探索的位子本来是给没看过的类型，只加一点点
    static let cap = 0.35, exploreCap = 0.10
    /// 喜好分低到这里就不加了，从这里到 0 慢慢加满
    static let floor = -0.2

    static func fits(_ a: DYAweme) -> Bool {
        a.live == nil && a.isAd != true && !a.isPicture && a.width > 0 && a.height > 0 && a.isTallFrame && a.duration > 0 && a.duration <= maxSeconds
    }
    static func bonus(liking: Double, cap: Double) -> Double { cap * min(1, max(0, (liking - floor) / -floor)) }
}

/// 本地推荐：网页推荐、相关视频、关注的人、喜欢的作者各拿一批 → 按喜好打分 → 边挑边打散，隔几条放一条没看过的类型。
/// 喜好怎么记、怎么打分见 DYTaste。
@MainActor @Observable
final class DYLocalFeed: DYFeedPlanner {
    static let shared = DYLocalFeed()

    enum Origin: String { case web, related, follow, creator, search, cache }
    /// charged：排进去时算过「该多拉几条来比」没有，收回时才知道要不要退
    private struct Meta { var origin: Origin; var seed = ""; var order = 0; var at: Date; var placed = false; var charged = false }

    /// 候选最多留多少条；挑一条大约要拿几条新的来比
    nonisolated static let poolKeep = 40
    nonisolated static let choices = 2.5
    /// 每 5 条里留 1 条给没怎么看过的类型
    nonisolated static let exploreEvery = 5
    /// 每 25 条里留 1 条给以前老是划走的类型：口味会变，不能划几次就再也看不到
    nonisolated static let retryEvery = 25
    /// 打分规则第几版：改了权重就加一，统计里才分得清改前改后
    nonisolated static let tuning = 6
    /// 看最近几条来打散：小类最多 2 条、大类最多 3 条、相关视频最多 2 条
    nonisolated static let window = 10
    /// 照着同一条视频找来的，总共最多放几条
    nonisolated static let perSeed = 2
    /// 候选里最多备几条图文；每放几条图文，让一条给没怎么看过的种类
    nonisolated static let pictureKeep = 12, pictureExplore = 8
    /// 搜图文：两次至少隔 5 分钟，一天最多 12 次；抖音要验证就停半天，免得连累自己搜东西
    nonisolated static let searchGap: TimeInterval = 300, searchPause: TimeInterval = 12 * 3600
    nonisolated static let searchesPerDay = 12

    /// 本次各来源放了几条（设置里能看到）
    private(set) var shown: [Origin: Int] = [:]
    private(set) var explored = 0
    private(set) var pictures = 0
    private(set) var taste = DYTaste()

    @ObservationIgnored private var scope: String?
    @ObservationIgnored private var meta: [String: Meta] = [:]
    /// 不是按分数挑的：explore 没看过的类型、retry 再试一次
    @ObservationIgnored private var kinds: [String: String] = [:]
    @ObservationIgnored private var badSeeds: Set<String> = []
    @ObservationIgnored private var seedShown: [String: Int] = [:]
    @ObservationIgnored private var oldSeedAt: [String: Date] = [:]
    @ObservationIgnored private var oldSeedUsed: Set<String> = []
    /// 统计用：挑中时的分、候选里有什么、拿去找相关的那条是什么类型
    @ObservationIgnored private var whys: [String: (parts: [Double], gap: Int, pool: [String: Int])] = [:]
    @ObservationIgnored private var seedTypes: [String: String] = [:]
    /// 这一轮挑中的、每条实际加的竖屏短视频分、排进列表那一刻的情况
    @ObservationIgnored private var picked: Set<String> = []
    @ObservationIgnored private var boosts: [String: Double] = [:]
    @ObservationIgnored private var shots: [String: (at: Int, shot: DYFeedShot)] = [:]
    @ObservationIgnored private var shotCount = 0
    @ObservationIgnored private var got: [String: Int] = [:]
    /// 最近放出来的类型、刚看过的类型
    @ObservationIgnored private var lastTypes: [String] = []
    @ObservationIgnored private var watchedTypes: [String] = []
    /// 每次重新挑之前算好：每种类型隔了几条没出现、各大类有多「相近」
    @ObservationIgnored private var gaps: [String: Int] = [:]
    @ObservationIgnored private var nearby: [String: Double] = [:]
    @ObservationIgnored private var topLikes: [String: Double] = [:]
    /// 这一轮挑的时间，算「想多看 / 少看」还剩多少
    @ObservationIgnored private var clock = Date()
    @ObservationIgnored private var owed = 20.0
    @ObservationIgnored private var changed = false
    @ObservationIgnored private var unsaved = 0
    @ObservationIgnored private var creatorStock: [DYAweme] = []
    @ObservationIgnored private var creatorAsked: Set<String> = []
    @ObservationIgnored private var creatorAfter = Date.distantPast
    @ObservationIgnored private var seedAfter = Date.distantPast
    @ObservationIgnored private var running = false
    // 搜来的图文：还没放进候选的、每个词翻到哪了、每种搜过几次
    @ObservationIgnored private var searchStock: [DYAweme] = []
    @ObservationIgnored private var creatorPictures: Set<String> = []
    @ObservationIgnored private var searchAt: [String: String] = [:]
    @ObservationIgnored private var searchUsed: [String: Int] = [:]
    @ObservationIgnored private var searchKinds: [String] = []
    @ObservationIgnored private var searchAfter = Date.distantPast
    /// 候选里有几条图文：算「候选够不够」时不算它们
    @ObservationIgnored private var pooledPictures = 0
    // 统计：刚记的几条（划回来再看要改同一行）、还没划走就点了赞的、刚关注的人
    // 短暂划回只合并统计，避免给刚看完的视频追加一次负反馈。按当前账号在内存中保存。
    @ObservationIgnored private var recentlyViewed: [String] = []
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
        meta = [:]; kinds = [:]; recentlyViewed = []; recentRows = []; pending = [:]; justFollowed = [:]; badSeeds = []
        seedShown = [:]; oldSeedAt = [:]; oldSeedUsed = []; whys = [:]; seedTypes = [:]; picked = []; boosts = [:]; shots = [:]; got = [:]; lastTypes = []; watchedTypes = []; creatorStock = []; creatorAsked = []
        searchStock = []; creatorPictures = []; searchAt = [:]; searchUsed = [:]; searchKinds = []; searchAfter = .distantPast; pooledPictures = 0; pictures = 0
        creatorAfter = .distantPast; seedAfter = .distantPast
        owed = 20; changed = false; unsaved = 0; shown = [:]; explored = 0
    }

    func save() {
        guard unsaved > 0, let scope else { return }
        do {
            let data = try JSONEncoder().encode(taste)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try data.write(to: file(scope), options: .atomic)
            // 真写进去了才算存过；没写成下次接着存
            unsaved = 0
        } catch { DYLiveModel.log("DDTASTE save fail \(error.localizedDescription)") }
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
        recentlyViewed = []
        unsaved = 1
        save()
        seedAfter = .distantPast
        changed = true
    }

    // MARK: 学（不管现在用哪种推荐都学，切过来就能用）

    /// feed：在推荐页看的才进统计，搜索、主页里点开的只学喜好
    func watched(_ a: DYAweme, played: Double, finished: Bool, auto: Bool = false, pages: Int = 1, feed: Bool = false, now: Date = Date()) {
        ensureScope()
        let score = taste.score(a, now: now)
        // 手机端匿名实验放的：只记统计，不学喜好
        if a.isTrial {
            if feed { record(a, score: score, played: played, finished: finished, auto: auto, pages: pages, r: nil, now: now) }
            return
        }
        let video = !a.isPicture && a.live == nil && a.isAd != true && a.images.isEmpty && a.duration > 0
        if video && played.isFinite && played >= 0.3 {
            let back = !finished && played <= 1 && played / a.duration <= 0.2 && recentlyViewed.contains(a.id)
            let uncertain = finished && played / a.duration < 0.2
            if back || uncertain {
                if feed { record(a, score: score, played: played, finished: finished, auto: auto, pages: pages, r: nil, now: now) }
                return
            }
        }
        guard let r = taste.watch(a, played: played, finished: finished, auto: auto, tired: tired(a), pages: pages, now: now) else { return }
        if video {
            recentlyViewed.removeAll { $0 == a.id }
            recentlyViewed.append(a.id)
            if recentlyViewed.count > 60 { recentlyViewed.removeFirst() }
        }
        if let type = DYTaste.typeKey(a) { watchedTypes = Array((watchedTypes + [type]).suffix(8)); seedTypes[a.id] = String(type.dropFirst(2)) }
        if feed { record(a, score: score, played: played, finished: finished, auto: auto, pages: pages, r: r, now: now) }
        // 只是看得久或划得快，不去动后面已经排好的，慢慢变
        noteChange(strong: false)
        DYLiveModel.log("DDTASTE watch\(auto ? "(auto)" : "") \(a.id) \(String(format: "%.0f/%.0f", played, a.duration)) r=\(String(format: "%.2f", r)) \(a.categories?.joined(separator: "/") ?? "-")")
    }

    // 被动看完不立即衍生一串相似视频。点赞、收藏仍可直接选作线索。
    func canSuggestRelated(_ a: DYAweme, auto: Bool, now: Date = Date()) -> Bool {
        ensureScope()
        guard active else { return true }
        guard !auto, !a.isTrial, !taste.turnedAway(a, now: now), taste.wanted(a, now: now) >= 0 else { return false }
        if a.isPicture { return taste.pictureMatch(a, now: now) > 0.08 }
        guard let key = DYTaste.typeKey(a) else { return false }
        return taste.familiarity(a, now: now) >= 1.5 && taste.liking(of: key, now: now) > 0.05
    }

    /// 这一类刚连着放了好几条：这时候划走多半是腻了
    private func tired(_ a: DYAweme) -> Bool {
        guard let type = DYTaste.typeKey(a) else { return false }
        return watchedTypes.filter { $0 == type }.count >= 2
    }

    func act(_ a: DYAweme?, _ action: DYTaste.Action, now: Date = Date()) {
        guard let a, !a.isAsk else { return }
        ensureScope()
        let score = taste.score(a, now: now)
        guard !a.isTrial else { return note(a.id, action.rawValue, score: score) }
        taste.act(a, action, now: now)
        note(a.id, action.rawValue, score: score)
        noteChange(strong: action != .comment)
        DYLiveModel.log("DDTASTE \(action.rawValue) \(a.id) \(a.categories?.joined(separator: "/") ?? "-")")
    }

    /// 不感兴趣：reasons 是弹窗里选的，没选就整条都算
    func dislike(_ a: DYAweme, _ reasons: [DYDislikeReason] = [], played: Double = 0, now: Date = Date()) {
        ensureScope()
        let score = taste.score(a, now: now)
        guard !a.isTrial else {
            note(a.id, DYTaste.Action.dislike.rawValue, score: score)
            return record(a, score: score, played: played, finished: false, r: nil, now: now)
        }
        taste.reject(a, reasons, now: now)
        note(a.id, DYTaste.Action.dislike.rawValue, score: score)
        // 马上就从列表里拿走，等不到划走那一步
        record(a, score: score, played: played, finished: false, r: nil, now: now)
        amend(a.id) { $0.b = reasons.map(\.label) }
        // 不喜欢的是内容：和它一起找来的也不要了
        if reasons.isEmpty || reasons.contains(where: \.isAboutContent), let seed = meta[a.id]?.seed, !seed.isEmpty { badSeeds.insert(seed) }
        noteChange(strong: true)
        DYLiveModel.log("DDTASTE dislike \(a.id) \(reasons.map(\.label).joined(separator: ","))")
    }

    /// 问过了（答没答都记，才知道多少人不想答）
    func asked(_ a: DYAweme) {
        ensureScope()
        note(a.id, "asked", score: taste.score(a))
    }

    /// 提问页的回答：这条怎么样、这类想多看还是少看
    func answered(_ a: DYAweme, feel: DYTaste.Action?, more: Int?, now: Date = Date()) {
        ensureScope()
        if let feel {
            note(a.id, feel.rawValue, score: taste.score(a, now: now))
            taste.act(a, feel, now: now)
        }
        if let more, let type = DYTaste.typeKey(a) {
            taste.want(type, Double(more), now: now)
            amend(a.id) { $0.j = more }
        }
        noteChange(strong: true)
        DYLiveModel.log("DDTASTE answer \(a.id) feel=\(feel?.rawValue ?? "-") more=\(more.map(String.init) ?? "-")")
    }

    /// 刚说了少来点：已经排在后面的也不放了
    func unwanted(_ a: DYAweme) -> Bool { !a.isTrial && taste.wanted(a) <= -1 }

    func forgive(_ key: String) {
        ensureScope()
        taste.forgive(key)
        noteChange(strong: true)
        save()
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

    /// 给已经记下的那条补上几项
    private func amend(_ id: String, _ change: (inout DYFeedRow) -> Void) {
        guard let i = recentRows.lastIndex(where: { $0.id == id }) else { return }
        change(&recentRows[i].row)
        store.append(recentRows[i].row, to: rowsFile)
    }

    private func record(_ a: DYAweme, score: Double, played: Double, finished: Bool, auto: Bool = false, pages: Int = 1, r: Double?, now: Date) {
        let early = pending.removeValue(forKey: a.id)
        var acts = early?.acts ?? []
        if let uid = a.author.uid, let at = justFollowed.removeValue(forKey: uid), now.timeIntervalSince(at) < 600 { acts.append("follow") }
        if let i = recentRows.lastIndex(where: { $0.id == a.id }) {
            var row = recentRows[i].row
            row.p = ((row.p + played) * 10).rounded() / 10
            row.f = row.f || finished
            row.x = row.x && auto
            if a.isPicture { row.i = [max(row.i?.first ?? 1, pages), a.images.count] }
            row.n = (row.n ?? 1) + 1
            row.r = [row.r, r].compactMap { $0 }.max()
            row.a += acts.filter { !row.a.contains($0) }
            recentRows[i].row = row
            store.append(row, to: rowsFile)
            return
        }
        // 上次退出时留下的几条，不知道当时是谁挑的，不记
        let mine = !a.isTrial && meta[a.id]?.placed == true, shot = shots[a.id]?.shot
        guard mine || !active || a.isTrial, a.live == nil, a.isAd != true, a.isPicture || a.duration > 0 else { return }
        let from = a.isTrial ? "phone" : mine ? (meta[a.id]?.origin ?? .web).rawValue : DYShortMix.shared.origin(a.id)
        let by = a.isTrial ? "phone" : !mine ? "web" : shot?.w == .cache ? "cache" : "local"
        func round2(_ v: Double) -> Double { (v * 100).rounded() / 100 }
        var row = DYFeedRow(t: Int(now.timeIntervalSince1970 * 1000), e: by, o: from, k: mine ? kinds[a.id] : nil,
                            d: a.duration.rounded(), p: (played * 10).rounded() / 10, f: finished, r: r.map(round2), s: round2(early?.score ?? score))
        if let last = recentRows.last?.row.t, row.t <= last { row.t = last + 1 }
        row.c = Array((a.categories ?? []).prefix(3))
        if a.isPicture {
            let l = DYPicture.labels(a)
            row.i = [pages, a.images.count]
            row.c = [l.top ?? "图文", l.main] + [l.subject, l.form].compactMap { $0 }.filter { $0 != l.main }.prefix(1)
        }
        row.h = Array((a.hashtagNames ?? []).prefix(6))
        row.u = Self.code(a.author.uid ?? "")
        row.a = acts
        row.m = DYShortMixLevel.current.perTen
        row.x = auto
        row.v = Self.tuning
        row.n = 1
        row.ks = shot
        if mine, let m = meta[a.id], m.origin == .web { row.webRank = m.order + 1 }
        row.z = UserDefaults.standard.bool(forKey: DYLaunchAutoNext.autoNextKey)
        row.y = [round2(log10(Double(max(a.stats.digg, 1)))), a.publishedAt.map { ((now.timeIntervalSince1970 - $0) / 86400).rounded() } ?? -1, a.height >= a.width ? 1 : 0]
        if mine, let why = whys[a.id] {
            row.w = why.parts.map(round2)
            row.g = why.gap
            row.l = why.pool
            if let seed = meta[a.id]?.seed, !seed.isEmpty { row.q = seedTypes[seed] ?? "?" }
        }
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
        var box = DYFeedExport(build: Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "", day: f.string(from: Date()), tuning: Self.tuning)
        box.settings = ["source": DYFeedSource.current.rawValue, "shortMix": "\(DYShortMixLevel.current.perTen)",
                        "autoNext": "\(UserDefaults.standard.bool(forKey: DYLaunchAutoNext.autoNextKey))"]
        box.taste = taste.summary()
        box.wants = Dictionary(uniqueKeysWithValues: (taste.wants ?? [:]).keys.map { ($0, (taste.wanted($0) * 100).rounded() / 100) })
        box.settings["pictures"] = DYPictureMix.current.rawValue
        box.settings["tallShort"] = "\(DYTallShort.isOn)"
        box.settings["portrait70"] = "\(UserDefaults.standard.bool(forKey: Self.portraitKey))"
        box.settings["landscapeOnly"] = "\(UserDefaults.standard.bool(forKey: Self.landscapeKey))"
        box.settings["phoneTrial"] = "\(UserDefaults.standard.bool(forKey: "douyin_phone_trial_v1"))"
        box.settings["ask"] = DYFeedAsk.Rate.current.rawValue
        box.loved = Dictionary(grouping: taste.loved ?? []) { String($0.type.dropFirst(2)) }.mapValues(\.count)
        box.session = got
        for (o, n) in shown { box.session["shown_" + o.rawValue] = n }
        for (k, n) in DYShortMix.shared.counts { box.session[k] = n }
        box.session["shown_pictures"] = pictures
        return await store.export(rowsFile, box)
    }

    // MARK: 挑（DYFeedPlanner）

    var active: Bool { DYFeedSource.current == .local }
    /// 前面只排好 4 条：排太多，刚点的赞要十几条以后才起作用；太少又来不及预加载
    var ahead: Int { 4 }
    func selectedPicture(_ id: String) -> Bool { picked.contains(id) }

    func needsMore(_ pool: Int) -> Bool { pool - pooledPictures < 12 || owed > 0 }
    func fetched(_ n: Int) {
        owed = max(owed - Double(n), -10)
        got["web_pages", default: 0] += 1
        got["web_items", default: 0] += n
    }

    func takeChange() -> Bool {
        defer { changed = false }
        return changed
    }

    nonisolated static let portraitKey = "douyin_portrait_mix_v1", landscapeKey = "douyin_wide_landscape_v1"

    /// 真的排进列表了：记下那一刻的情况，再算数。同一条不会算两次
    func placed(_ items: [DYAweme], how: DYFeedShot.Way, wideOnly: Bool = false) {
        ensureScope()
        for a in items { shoot(a, how, wideOnly: wideOnly) }
        // 网页推荐、手机端实验不归本地推荐算账
        guard how != .web, how != .phone else { return }
        for a in items where !a.isTrial && meta[a.id]?.placed != true {
            if meta[a.id] == nil { meta[a.id] = Meta(origin: how == .cache ? .cache : .web, at: Date()) }
            // 图文不从网页推荐里挑，启动缓存也不是刚拉的，不用为它们多拉
            let charge = !a.isPicture && how != .cache
            if charge { owed = min(owed + Self.choices, 40) }
            meta[a.id]?.charged = charge
            meta[a.id]?.placed = true
            if a.isPicture { pictures += 1 }
            shown[meta[a.id]!.origin, default: 0] += 1
            if let seed = meta[a.id]?.seed, !seed.isEmpty { seedShown[seed, default: 0] += 1 }
            if kinds[a.id] != nil { explored += 1 }
        }
    }

    /// 排好了又收回去重挑的，不算放过
    func unplaced(_ items: [DYAweme]) {
        for a in items {
            shots[a.id] = nil
            guard let m = meta[a.id], m.placed else { continue }
            if m.charged { owed -= Self.choices }
            meta[a.id]?.placed = false
            meta[a.id]?.charged = false
            if a.isPicture { pictures -= 1 }
            shown[m.origin, default: 0] -= 1
            if !m.seed.isEmpty { seedShown[m.seed, default: 0] -= 1 }
            if kinds.removeValue(forKey: a.id) != nil { explored -= 1 }
        }
    }

    private func shoot(_ a: DYAweme, _ how: DYFeedShot.Way, wideOnly: Bool) {
        let known = a.width.isFinite && a.height.isFinite && a.width > 0 && a.height > 0, d = UserDefaults.standard
        // 按分数挑好的那几条之外，是固定 70% 竖屏时从后备里补上来的
        let way = how == .pick && !picked.contains(a.id) ? .spare : how, scored = way == .pick || way == .spare
        shotCount += 1
        shots[a.id] = (shotCount, DYFeedShot(
            w: way, g: !known ? "none" : a.isTallFrame ? "tall" : a.width > a.height * 1.05 ? "wide" : "near",
            d: a.duration.isFinite && a.duration > 0 ? Int((a.duration * 1000).rounded()) : 0,
            n: a.live == nil && a.isAd != true && !a.isPicture && a.images.isEmpty,
            b: scored ? ((boosts[a.id] ?? 0) * 1000).rounded() / 1000 : 0, k: scored ? kinds[a.id] : nil,
            o: DYTallShort.isOn, m: DYShortMixLevel.current.perTen, q: d.bool(forKey: Self.portraitKey), l: wideOnly, v: Self.tuning))
        if shots.count > 400 { shots = shots.filter { $0.value.at > shotCount - 200 } }
    }

    func arrange(_ pool: [DYAweme], after existing: [DYAweme], count: Int, allow: @MainActor ([DYAweme]) -> [DYAweme]) -> [DYAweme] {
        arrange(pool, after: existing, count: count, now: Date(), level: .current, allow: allow)
    }

    /// 候选池重新排：最前面 count 条是挑好的，后面按分数排，分数太低的扔掉
    func arrange(_ pool: [DYAweme], after existing: [DYAweme], count: Int, now: Date, level: DYShortMixLevel,
                 mix pictureMix: DYPictureMix = .current, seen: (String) -> Bool = DYFeedModel.isSeen, allow: @MainActor ([DYAweme]) -> [DYAweme]) -> [DYAweme] {
        ensureScope()
        var have = Set(existing.map(\.id))
        var list = pool.filter { have.insert($0.id).inserted }
        let batch = list.filter { meta[$0.id] == nil }, arrived = Set(batch.map(\.id))
        for (i, a) in batch.enumerated() { meta[a.id] = Meta(origin: .web, order: i, at: now) }
        // 上回挑中但没放出去的，重新算
        for a in list { kinds[a.id] = nil; whys[a.id] = nil; boosts[a.id] = nil }
        picked = []
        // 别处拿来的：每种在候选里留一点就够，其余先放着
        func room(_ o: Origin, _ cap: Int) -> Int { max(0, cap - list.filter { meta[$0.id]?.origin == o && !$0.isPicture }.count) }
        func join(_ items: [(DYAweme, String)], _ o: Origin) {
            for (a, seed) in items where have.insert(a.id).inserted {
                meta[a.id] = Meta(origin: o, seed: seed, order: 0, at: now)
                list.append(a)
            }
        }
        let mix = DYShortMix.shared
        join(mix.drainRelated(room(.related, 12), perSeed: 3), .related)
        join(mix.drainFollow(room(.follow, 6)).map { ($0, "") }, .follow)
        let k = min(room(.creator, 4), creatorStock.count)
        join(creatorStock.prefix(k).map { ($0, "") }, .creator)
        creatorStock.removeFirst(k)
        if pictureMix != .off {
            // 先让新候选进场比较，再截断。旧图文占满池子时也能看到更合适的图。
            let free = max(0, Self.pictureKeep - list.filter(\.isPicture).count)
            for (a, seed) in mix.drainPictures(max(2, free)) { join([(a, seed)], seed.isEmpty ? .follow : .related) }
            let n = min(max(3, Self.pictureKeep - list.filter(\.isPicture).count), searchStock.count)
            for a in searchStock.prefix(n) { join([(a, "")], creatorPictures.contains(a.id) ? .creator : .search) }
            searchStock.removeFirst(n)
        }

        list = allow(list).filter { a in
            guard let m = meta[a.id] else { return true }
            if a.live != nil { return now.timeIntervalSince(m.at) < 300 }   // 直播过一会儿就下播了
            // 找来好一会儿都没挑中的相关视频不留了，腾地方给别的类型
            if m.origin == .related, now.timeIntervalSince(m.at) > (a.isPicture ? 1800 : 300) { return false }
            return !seen(a.id) && (m.seed.isEmpty || !badSeeds.contains(m.seed) && seedShown[m.seed, default: 0] < Self.perSeed)
        }
        clock = now
        gaps = [:]
        for (i, a) in existing.suffix(30).reversed().enumerated() {
            if let t = DYTaste.typeKey(a), gaps[t] == nil { gaps[t] = i }
        }
        lastTypes = existing.suffix(15).compactMap { DYTaste.typeKey($0) }
        topLikes = taste.topLevel(now: now)
        nearby = DYInterestMap.nearby(topLikes)
        let tallFirst = DYTallShort.isOn
        /// 优先竖屏短视频：想少看的、最近点过不感兴趣的不加
        func boost(_ a: DYAweme, _ liking: Double, _ cap: Double) -> Double {
            guard tallFirst, DYTallShort.fits(a), taste.wanted(a, now: now) >= 0, !taste.turnedAway(a, now: now) else { return 0 }
            return DYTallShort.bonus(liking: liking, cap: cap)
        }
        var rest = list.map { a in
            let liking = taste.score(a, near: 0.25 * near(a), now: now), extra = boost(a, liking, DYTallShort.cap)
            if extra > 0 { boosts[a.id] = extra }
            return (item: a, liking: liking, base: base(a, liking, now: now, level: level) + extra)
        }
        // 图文走单独的位子，不和视频比分数：两边的分不是一回事
        var albums = pictureMix == .off ? [] : rest.filter { $0.item.isPicture }
        rest.removeAll { $0.item.isPicture }
        // 明显不喜欢的不放（除非没别的可放了），留最新的几条，隔很久再试一次
        // 亲口说过不看的类型，再试一次也不放
        func refused(_ a: DYAweme) -> Bool { taste.wanted(a, now: now) <= -2.5 }
        let disliked = rest.filter { $0.liking <= -0.5 || refused($0.item) }
        // 图文也一样：不爱看的种类不放，四十条都没有图文时再试一条（亲口说过不看的不试）
        let dull = albums.filter { $0.liking <= -0.3 && $0.liking > -1.1 && taste.wanted($0.item, now: now) > -1 }.sorted { $0.liking > $1.liking }.prefix(2)
        albums.removeAll { $0.liking <= -0.3 || taste.wanted($0.item, now: now) <= -2 }
        if rest.count - disliked.count >= count { rest.removeAll { $0.liking <= -0.5 || refused($0.item) } }
        var again = disliked.filter { $0.liking > -1.1 && !refused($0.item) && $0.item.live == nil && $0.item.isAd != true && (level == .off || !isLong($0.item)) }.suffix(3)

        var recent = Array(existing.suffix(Self.window - 1)), picks: [DYAweme] = []
        let pool = Dictionary(grouping: rest.compactMap { $0.item.categories?.first }) { $0 }.mapValues(\.count)
        func explain(_ a: DYAweme, _ liking: Double) {
            whys[a.id] = ([liking, quality(a, now: now), lengthBonus(a, level), comeback(a, now: now), near(a), -repetition(a, recent, level)],
                          DYTaste.typeKey(a).flatMap { gaps[$0] } ?? -1, pool)
        }
        let every = pictureMix.every(liking: taste.liking(of: DYPicture.all, now: now) + 0.15 * taste.wanted(DYPicture.all, now: now))
        var since = Array(existing.suffix(40).reversed()).firstIndex(where: \.isPicture) ?? 40
        var lately = Array(existing.suffix(80).filter(\.isPicture).suffix(6)), albumCount = existing.filter(\.isPicture).count
        let videos = existing.count - albumCount
        var videoTail = Array(existing.reversed().lazy.filter { !$0.isPicture }.prefix(9).reversed())
        while picks.count < count, !(rest.isEmpty && albums.isEmpty) {
            // 轮到图文了，或者视频一条都没有了。刚打开的头两条不放
            if rest.isEmpty || since >= every - 1 && existing.count + picks.count >= 2,
               let i = bestPicture(albums, lately: lately, recent: recent, fresh: albumCount % Self.pictureExplore == Self.pictureExplore - 1, now: now) {
                let c = albums.remove(at: i)
                if taste.familiarity(c.item, now: now) < 1.5 { kinds[c.item.id] = "explore" }
                explain(c.item, c.liking)
                picks.append(c.item)
                recent.append(c.item)
                if recent.count >= Self.window { recent.removeFirst() }
                lately = Array((lately + [c.item]).suffix(6))
                albumCount += 1
                since = 0
                continue
            }
            if pictureMix != .off, albums.isEmpty, since >= 40, existing.count + picks.count >= 40, let c = dull.first {
                kinds[c.item.id] = "retry"
                explain(c.item, c.liking)
                picks.append(c.item)
                recent.append(c.item)
                if recent.count >= Self.window { recent.removeFirst() }
                lately = Array((lately + [c.item]).suffix(6))
                albumCount += 1
                since = 0
                continue
            }
            guard !rest.isEmpty else { break }
            since += 1
            // 第几条视频：图文不占「探索」的位子
            let place = videos + picks.filter { !$0.isPicture }.count + 1, explore = place % Self.exploreEvery == 0
            defer {
                if let item = picks.last, !item.isPicture {
                    videoTail.append(item)
                    if videoTail.count > 9 { videoTail.removeFirst() }
                }
            }
            // 探索的位子一半给「喜欢这些的人多半也喜欢」的类型，一半随便试
            let lean = place % (Self.exploreEvery * 2) == 0 ? 1.0 : 0.2
            if place % Self.retryEvery == 0, let c = again.popLast(),
               !recent.contains(where: { $0.categories?.first == c.item.categories?.first }) {
                rest.removeAll { $0.item.id == c.item.id }
                kinds[c.item.id] = "retry"
                boosts[c.item.id] = nil
                explain(c.item, c.liking)
                picks.append(c.item)
                recent.append(c.item)
                if recent.count >= Self.window { recent.removeFirst() }
                continue
            }
            var best: (i: Int, score: Double)?
            // 每十条在一个稳定的伪随机位置尝试网页原序对照。仍尊重过滤、去重和间隔。
            // 只在同一批新网页候选里做比较，不能把图文或过期的后备候选当对照。
            let slot = (place - 1) % 10
            if slot > 0, slot <= videoTail.count, slot == 1 + Int((jitter(videoTail[videoTail.count - slot].id) + 0.05) * 90) {
                let eligible = rest.indices.filter { i in
                    let c = rest[i], a = c.item
                    return arrived.contains(a.id) && a.live == nil && a.isAd != true &&
                        c.liking > -0.5 && taste.wanted(a, now: now) >= 0 && !taste.turnedAway(a, now: now) &&
                        repetition(a, recent, level) < 0.5
                }
                if eligible.count >= 2, let i = eligible.min(by: { (meta[rest[$0].item.id]?.order ?? 0) < (meta[rest[$1].item.id]?.order ?? 0) }) {
                    best = (i, 0)
                    kinds[rest[i].item.id] = "control"
                    boosts[rest[i].item.id] = nil
                }
            }
            if explore && best == nil {
                for (i, c) in rest.enumerated() where canExplore(c.item, c.liking, now: now, level: level) {
                    // 没看过的类型谈不上喜好，看大家喜不喜欢
                    let s = quality(c.item, now: now) * 3 + lengthBonus(c.item, level) + jitter(c.item.id) + lean * branch(c.item) - repetition(c.item, recent, level)
                        + boost(c.item, c.liking, DYTallShort.exploreCap)
                    if best == nil || s > best!.score { best = (i, s) }
                }
                if let best {
                    let a = rest[best.i].item
                    kinds[a.id] = taste.familiarity(a, now: now) >= 1.5 ? "back" : branch(a) > 0.1 ? "near" : "explore"
                    boosts[a.id] = boost(a, rest[best.i].liking, DYTallShort.exploreCap)
                }
            }
            if best == nil {
                for (i, c) in rest.enumerated() {
                    let s = c.base - repetition(c.item, recent, level)
                    if best == nil || s > best!.score { best = (i, s) }
                }
            }
            let chosen = rest.remove(at: best!.i), a = chosen.item
            explain(a, chosen.liking)
            picks.append(a)
            recent.append(a)
            if recent.count >= Self.window { recent.removeFirst() }
        }
        picked = Set(picks.map(\.id))
        rest.sort { $0.base > $1.base }
        // 留一些没看过的类型，不然探索时没得挑
        let fresh = rest.filter { isNew($0.item, $0.liking, now: now, level: level) }.prefix(8).map(\.item.id)
        var left = Self.poolKeep - fresh.count
        // 同一小类最多留 5 条，不然候选里很快只剩分数最高的那几类
        var perType: [String: Int] = [:]
        let kept = rest.filter { c in
            if fresh.contains(c.item.id) { return true }
            if let t = DYTaste.typeKey(c.item) {
                guard perType[t, default: 0] < 5 else { return false }
                perType[t, default: 0] += 1
            }
            left -= 1
            return left >= 0
        }
        // 图文每种最多留 3 条
        var perKind: [String: Int] = [:]
        albums.sort { $0.base > $1.base }
        let spare = albums.filter { c in
            let t = DYTaste.typeKey(c.item) ?? ""
            perKind[t, default: 0] += 1
            return perKind[t]! <= 3
        }.prefix(Self.pictureKeep).map(\.item) + dull.map(\.item).filter { a in !picks.contains { $0.id == a.id } }
        pooledPictures = spare.count
        let used = Set(picks.map(\.id)).union(kept.map(\.item.id))
        let out = picks + kept.map(\.item) + again.map(\.item).filter { !used.contains($0.id) } + spare
        if meta.count > 600 {
            let live = Set(out.map(\.id)).union(existing.suffix(60).map(\.id))
            meta = meta.filter { live.contains($0.key) }
            kinds = kinds.filter { live.contains($0.key) }
            whys = whys.filter { live.contains($0.key) }
            boosts = boosts.filter { live.contains($0.key) }
            if seedTypes.count > 1000 { seedTypes = [:] }
        }
        if let a = picks.first {
            DYLiveModel.log("DDLOCAL pick=\(picks.count)/\(list.count) first=\(a.id) \(meta[a.id]?.origin.rawValue ?? "-") \(a.categories?.joined(separator: "/") ?? "-") owed=\(Int(owed))")
        }
        return out
    }

    /// 图文里挑一条：看喜好，和前几条图文不能老是同一种；fresh = 这回让给没怎么看过的种类
    private func bestPicture(_ list: [(item: DYAweme, liking: Double, base: Double)], lately: [DYAweme], recent: [DYAweme], fresh: Bool, now: Date) -> Int? {
        var best: (i: Int, score: Double)?
        let types = lately.map { DYTaste.typeKey($0) }
        for (i, c) in list.enumerated() {
            let a = c.item, type = DYTaste.typeKey(a), want = taste.wanted(a, now: now), n = types.filter { $0 == type }.count
            // 嫌多的：最近 6 条图文里有过就先不放
            if want <= -1, n > 0 { continue }
            let affinity = taste.pictureMatch(a, now: now)
            // 来源、热度和随机扰动只用来打破近似平局。具体兴趣优先，减少无关图文插入。
            var s = c.liking + 0.3 * (c.base - c.liking) + 0.9 * affinity + 0.15 * want
            if DYPicture.labels(a).main == DYPicture.other && affinity <= 0 { s -= 0.22 }
            if fresh, affinity >= 0, want >= 0, taste.familiarity(a, now: now) < 1.5 { s += 0.18 }
            if types.last == type { s -= want >= 1.5 ? 0.2 : 0.45 }
            if n >= (want >= 1.5 ? 4 : 3) { s -= 1.6 }
            if let uid = a.author.uid, (recent + lately).contains(where: { $0.author.uid == uid }) { s -= 2 }
            if best == nil || s > best!.score { best = (i, s) }
        }
        return best?.i
    }

    /// 单看这一条值多少分
    private func base(_ a: DYAweme, _ liking: Double, now: Date, level: DYShortMixLevel) -> Double {
        let m = meta[a.id]
        var s = liking + quality(a, now: now) + lengthBonus(a, level) + jitter(a.id)
        switch m?.origin ?? .web {
        // 抖音自己排的先后也有参考价值
        case .web, .cache: s += 0.1 * max(0, 1 - Double(m?.order ?? 0) / 10)
        case .related: s += 0.1
        case .follow: s += 0.2
        case .creator: s += 0.1
        case .search: break
        }
        s += comeback(a, now: now) + 0.15 * taste.wanted(a, now: now)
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
        if a.isPicture { return 0 }
        if isLong(a) { return -p }
        return a.live == nil && a.duration <= DYShortMix.maxSeconds ? p : 0
    }

    /// 喜欢的类型好一阵没出现了，往前提一提
    private func comeback(_ a: DYAweme, now: Date) -> Double {
        guard let t = DYTaste.typeKey(a) else { return 0 }
        let want = taste.wanted(a, now: now)
        if !a.isPicture && want <= 0 && taste.familiarity(a, now: now) < 1.5 { return 0 }
        guard want > -0.5 else { return 0 }
        let v = max(taste.liking(of: t, now: now), want * 0.15)
        return v > 0.05 ? 0.4 * min(1, v * 2.5) * Double(min(gaps[t] ?? 30, 20)) / 20 : 0
    }

    /// 没怎么看过，或者三十条里都没出现过，又不讨厌
    private func canExplore(_ a: DYAweme, _ liking: Double, now: Date, level: DYShortMixLevel) -> Bool {
        guard taste.wanted(a, now: now) > -0.5 else { return false }
        return isNew(a, liking, now: now, level: level)
            || a.live == nil && a.isAd != true && (level == .off || !isLong(a)) && liking > -0.2 && DYTaste.typeKey(a).map { gaps[$0] == nil } == true
    }

    private func near(_ a: DYAweme) -> Double { DYTaste.topName(a).flatMap { nearby[$0] } ?? 0 }

    /// 探索时先试哪种：喜欢的大类里没看过的小类（爱看猫 → 狗），或者「喜欢这些的人多半也喜欢」的大类
    private func branch(_ a: DYAweme) -> Double {
        guard let top = a.categories?.first else { return 0 }
        return max(-1, min(1, (nearby[top] ?? 0) + 1.5 * (topLikes[top] ?? 0)))
    }

    private func isNew(_ a: DYAweme, _ liking: Double, now: Date, level: DYShortMixLevel) -> Bool {
        a.live == nil && a.isAd != true && (level == .off || !isLong(a))
            && taste.familiarity(a, now: now) < 1.5 && liking > -0.2
    }

    /// 打散：和刚放过的太像就往后排
    private func repetition(_ a: DYAweme, _ recent: [DYAweme], _ level: DYShortMixLevel) -> Double {
        var p = 0.0
        if let uid = a.author.uid, recent.contains(where: { $0.author.uid == uid }) { p += 2 }
        let top = DYTaste.topName(a), type = DYTaste.typeKey(a)
        // 小类仍在试探时，同一个窗口里先给别的类型机会。候选贫乏时允许降级。
        let want = taste.wanted(a, now: clock)
        if let type, want < 1.5 {
            let uncertain = taste.familiarity(a, now: clock) < 1.5
            if recent.suffix(uncertain ? 9 : 5).contains(where: { DYTaste.typeKey($0) == type }) { p += 1.8 }
            if let top, recent.suffix(uncertain ? 4 : 2).contains(where: { DYTaste.topName($0) == top }) { p += uncertain ? 1.2 : 0.35 }
        }
        let last = Array(recent.suffix(3).reversed())
        for (i, b) in last.enumerated() {
            let w = [1, 0.6, 0.3][i]
            if let type, type == DYTaste.typeKey(b) { p += i == 0 ? 2 : 0.6 * w } else if let top, top == DYTaste.topName(b) { p += 0.4 * w }
        }
        // 再喜欢，10 条里同一小类最多 2 条、同一大类最多 3 条。说过想多看的各放宽 1 条，嫌多的只放 1 条
        let most = want >= 1.5 ? 3 : want <= -0.5 ? 1 : 2
        if let type, recent.filter({ DYTaste.typeKey($0) == type }).count >= most { p += 2 }
        if let top, recent.filter({ DYTaste.topName($0) == top }).count >= (want >= 1.5 ? 4 : 3) { p += 1.5 }
        // 说过「太多了」：20 条里最多 1 条
        if want <= -1.5, let type, let gap = gaps[type], gap < 20 { p += 2 }
        // 照着同一条找来的别挤在一起；相关视频整体也只占一小部分
        if let s = meta[a.id]?.seed, !s.isEmpty {
            let near = recent.compactMap { meta[$0.id]?.seed }.filter { !$0.isEmpty }
            if near.contains(s) { p += 1.5 }
            if near.count >= 2 { p += 1.5 }
        }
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
        DYShortMix.shared.pace = active ? 60 : 15
        guard active, !running else { return }
        running = true
        defer { running = false }
        ensureScope()
        let me = scope
        // 隔一阵拿一条以前喜欢、最近没出现过的类型去找相关的
        if DYShortMix.shared.wantsOld, let id = oldSeed(now) { DYShortMix.shared.offer(id) }
        if taste.seeded == nil || taste.loved == nil || taste.pictured == nil, now >= seedAfter {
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
                if taste.seeded == nil || taste.loved == nil { taste.seed(got, now: now) } else { taste.seedPictures(got, now: now) }
                noteChange(strong: true)
                save()
            }
            DYLiveModel.log("DDTASTE seed n=\(got.count) withCategory=\(got.filter { $0.categories?.isEmpty == false }.count) pictures=\(got.filter(\.isPicture).count)")
        }
        await findPictures(bridge, now: now, seen: seen)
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
            if DYPictureMix.current != .off {
                let pics = page.items.filter { DYShortMix.isPicture($0) && !seen($0.id) }.prefix(2)
                searchStock = pics + searchStock
                creatorPictures.formUnion(pics.map(\.id))
                got["creator_pics", default: 0] += pics.count
            }
            DYLiveModel.log("DDLOCAL creator n=\(page.items.count) take=\(good.count)")
        } catch {
            creatorAfter = now.addingTimeInterval(600)
            DYLiveModel.log("DDLOCAL creator fail \(error.localizedDescription)")
        }
    }

    // MARK: 搜图文

    private static let searchKey = "douyin_picture_search_v1"

    /// 网页推荐不给图文，关注的人也不一定发，备着的不够时按喜欢的种类去搜一页
    private func findPictures(_ bridge: DouyinBridge, now: Date, seen: (String) -> Bool) async {
        let mix = DYPictureMix.current
        guard mix != .off, taste.wanted(DYPicture.all, now: now) > -1.5, searchStock.count < 4, pooledPictures < 6, now >= searchAfter else { return }
        // 今天搜了几次、停到什么时候：重开 App 也接着算
        let d = UserDefaults.standard, saved = d.dictionary(forKey: Self.searchKey) as? [String: Double] ?? [:]
        let day = (now.timeIntervalSince1970 / 86400).rounded(.down), used = saved["day"] == day ? saved["used"] ?? 0 : 0
        guard now.timeIntervalSince1970 >= saved["until"] ?? 0, used < Double(Self.searchesPerDay), let (kind, word) = pictureQuery(now) else { return }
        searchAfter = now.addingTimeInterval(Self.searchGap)
        func note(until: Double) { d.set(["day": day, "used": used + 1, "until": until], forKey: Self.searchKey) }
        note(until: now.timeIntervalSince1970 + 60)
        searchKinds = Array((searchKinds + [kind]).suffix(4))
        searchUsed[kind, default: 0] += 1
        got["search_asked", default: 0] += 1
        let me = scope
        do {
            let page = try await bridge.searchGeneral(word, offset: searchAt[word] ?? "0")
            ensureScope()
            guard me == scope else { return }
            searchAt[word] = page.hasMore && !page.items.isEmpty ? page.cursor : nil
            let have = Set(searchStock.map(\.id))
            // 没几个人点赞的多半是凑数的
            let good = page.items.filter { DYShortMix.isPicture($0) && $0.stats.digg >= 300 && !seen($0.id) && !have.contains($0.id) && meta[$0.id] == nil }
            // 搜的词并不保证结果属于该类。优先保留有实际标签或兴趣匹配的作品。
            let ranked = good.map { a -> (item: DYAweme, value: Double) in
                let l = DYPicture.labels(a)
                let matches = l.main == kind || l.form == kind || l.subject == kind
                return (a, taste.score(a, now: now) + taste.pictureMatch(a, now: now) + (matches ? 0.35 : 0))
            }
            searchStock += ranked.sorted { $0.value > $1.value }.prefix(Self.pictureKeep).map(\.item)
            got["search_items", default: 0] += page.items.count
            got["search_pics", default: 0] += good.count
            DYLiveModel.log("DDLOCAL pictures word=\(word) n=\(page.items.count) take=\(good.count)")
        } catch {
            let text = error.localizedDescription, blocked = text.contains("验证"), wait = blocked ? Self.searchPause : 1800
            got[blocked ? "search_blocked" : "search_failed", default: 0] += 1
            note(until: now.timeIntervalSince1970 + wait)
            DYLiveModel.log("DDLOCAL pictures fail \(text)")
        }
    }

    /// 搜哪种、用什么词：喜欢的种类多搜；每 3 次有一次换没怎么看过的。那种里有喜欢的话题就搜「话题 图片」
    func pictureQuery(_ now: Date) -> (kind: String, word: String)? {
        let count = searchUsed.values.reduce(0, +), fresh = count % 5 == 4, lately = Array(searchKinds.reversed())
        let list = (DYPicture.subjects + DYPicture.forms).enumerated().compactMap { i, k -> (k: DYPicture.Kind, s: Double)? in
            let x = taste.interest(k, now: now), top = k.tops.map { taste.wanted("1:" + $0, now: now) }.min() ?? 0
            guard x.value > -0.12, taste.wanted("p:" + k.name, now: now) > -1, top > -1 else { return nil }
            var s = x.value - Double(i) / 1000
            // 还没看过什么的时候先从大家都爱看的开始
            if k.name == "梗图" || k.name == "动漫图" { s += 0.05 }
            if let ago = lately.firstIndex(of: k.name) { s -= (x.value > 0.15 ? 0.23 : 0.5) / Double(ago + 1) }
            // 保留主兴趣，连续搜过同类后换个方向，避免第一页的兴趣占满全部搜索。
            if lately.prefix(2).allSatisfy({ $0 == k.name }), lately.count >= 2 { s -= 1 }
            if fresh { s = 0.5 * s - 0.1 * min(x.seen, 5) - 0.3 * Double(searchUsed[k.name] ?? 0) }
            return (k, s)
        }
        guard let k = list.max(by: { $0.s < $1.s })?.k else { return nil }
        let n = searchUsed[k.name] ?? 0, topics = taste.topics(of: k, now: now)
        if n % 2 == 0, !topics.isEmpty { return (k.name, topics[(n / 2) % min(topics.count, 3)] + " 图片") }
        return (k.name, k.searches[n % k.searches.count])
    }

    /// 以前喜欢的里挑一条：最近 15 条里没出现过的类型，最久没拿去找过的先来，再看哪种更喜欢
    private func oldSeed(_ now: Date) -> String? {
        let groups = Dictionary(grouping: (taste.loved ?? []).filter { !oldSeedUsed.contains($0.id) && (!lastTypes.contains($0.type) || taste.wanted($0.type, now: now) >= 1.5) }, by: \.type)
            .filter { taste.liking(of: $0.key, now: now) > 0 && taste.wanted($0.key, now: now) > -0.5 }
        let best = groups.keys.min { a, b in
            let x = oldSeedAt[a] ?? .distantPast, y = oldSeedAt[b] ?? .distantPast
            if x != y { return x < y }
            let v = taste.liking(of: a, now: now), w = taste.liking(of: b, now: now)
            return v != w ? v > w : a < b
        }
        guard let best, let pick = groups[best]?.last else { return nil }
        oldSeedAt[best] = now
        oldSeedUsed.insert(pick.id)
        seedTypes[pick.id] = "old:" + pick.type.dropFirst(2)
        return pick.id
    }

    // MARK: 给设置页看的

    var status: String {
        let parts: [(String, Int)] = [("网页", shown[.web] ?? 0), ("相关", shown[.related] ?? 0), ("关注", shown[.follow] ?? 0), ("喜欢的作者", shown[.creator] ?? 0), ("搜来的", shown[.search] ?? 0)]
        guard parts.contains(where: { $0.1 > 0 }) else { return "" }
        return "本次放了" + parts.map { "\($0.0) \($0.1)" }.joined(separator: "、") + "，其中探索 \(explored)、图文 \(pictures)"
    }
    var learned: String {
        if taste.watched == 0, taste.seeded == nil { return "还没开始了解你" }
        return "学了 \(taste.watched) 条观看" + (taste.seeded.map { $0 > 0 ? "、\($0) 条喜欢和收藏" : "" } ?? "")
    }
}
