import Foundation
import Observation

/// 推荐里混多少短视频。网页版推荐一半以上是 3 分钟以上的长视频，和手机端差很远，
/// 这里把「和你看完、点赞的短视频相似的」和「关注的人发的短视频」穿插进去。
enum DYShortMixLevel: String, CaseIterable, Identifiable {
    case off, few, normal, many

    static let key = "douyin_short_mix_v1"
    static let defaultLevel = DYShortMixLevel.normal
    static var current: DYShortMixLevel {
        UserDefaults.standard.string(forKey: key).flatMap(DYShortMixLevel.init(rawValue:)) ?? defaultLevel
    }

    var id: String { rawValue }
    /// 每 10 条里混几条
    var perTen: Int {
        switch self {
        case .off: 0
        case .few: 2
        case .normal: 3
        case .many: 5
        }
    }
    var title: String {
        switch self {
        case .off: "关"
        case .few: "少"
        case .normal: "中"
        case .many: "多"
        }
    }
    var detail: String {
        self == .off ? "只看抖音推荐的" : "每 10 条混约 \(perTen) 条相关的、关注的人发的短视频"
    }
    /// 用本地推荐时，同一个设置管短视频要优先多少
    var localDetail: String {
        self == .off ? "长短一样对待，只看喜好（「优先竖屏短视频」另算）" : "1 分半以内的加分，3 分钟以上的减分，不分横竖"
    }
}

/// 推荐里放多少图文。抖音网页推荐本身几乎不给，要从关注的人、相关推荐、喜欢的作者和搜索里找
enum DYPictureMix: String, CaseIterable, Identifiable {
    case off, auto, few, many

    static let key = "douyin_picture_mix_v1"
    static let defaultMix = DYPictureMix.auto
    static var current: DYPictureMix {
        UserDefaults.standard.string(forKey: key).flatMap(DYPictureMix.init(rawValue:)) ?? defaultMix
    }

    var id: String { rawValue }
    var title: String {
        switch self {
        case .off: "不放"
        case .auto: "自动"
        case .few: "少"
        case .many: "多"
        }
    }
    var detail: String {
        switch self {
        case .off: "推荐里不出现图文"
        case .auto: "看你爱不爱看，每 3～20 条放 1 条"
        case .few: "每 10 条放 1 条"
        case .many: "每 3 条放 1 条"
        }
    }
    /// 每几条放一条；liking 是对图文整体的喜好（-1…1），只有「自动」用
    func every(liking v: Double) -> Int {
        switch self {
        case .off: .max
        case .auto: v < -0.5 ? 20 : v < -0.2 ? 10 : v < 0.2 ? 5 : v < 0.45 ? 4 : 3
        case .few: 10
        case .many: 3
        }
    }
}

@MainActor @Observable
final class DYShortMix {
    static let shared = DYShortMix()
    /// 1 分半以内算短视频。相关视频的长短跟着原视频走，所以只拿短视频去找
    nonisolated static let maxSeconds = 90.0
    nonisolated static let seedCap = 20

    private struct Candidate { let item: DYAweme; let seed: String }

    /// 本次混进推荐的条数（设置里能看到）
    private(set) var relatedShown = 0
    private(set) var followShown = 0

    @ObservationIgnored private var strong: [String] = []
    @ObservationIgnored private var weak: [String] = []
    /// 以前喜欢的（本地推荐给的），和最近看的轮着找
    @ObservationIgnored private var old: [String] = []
    @ObservationIgnored private var lastWasOld = true
    @ObservationIgnored private var usedSeeds: Set<String> = []
    @ObservationIgnored private var related: [Candidate] = []
    @ObservationIgnored private var follow: [DYAweme] = []
    /// 关注（seed 空着）和相关推荐里的图文，单独放，不和短视频抢位子
    @ObservationIgnored private var pictures: [Candidate] = []
    @ObservationIgnored private var pictureSeeds: Set<String> = []
    /// 拿图文去找相关的，连着几次空手回来就不再试
    @ObservationIgnored private var pictureMisses = 0
    /// 混进去的 → 是照着哪条找来的（关注的人发的记空串）
    @ObservationIgnored private var placed: [String: String] = [:]
    @ObservationIgnored private var credit = 0.0
    @ObservationIgnored private var lastWasFollow = true
    @ObservationIgnored private var lastSeed = ""

    @ObservationIgnored private var running = false
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var triedLikes = false
    @ObservationIgnored private var relatedAfter = Date.distantPast
    @ObservationIgnored private var relatedMisses = 0
    @ObservationIgnored private var followAfter = Date.distantPast
    @ObservationIgnored private var followCursor = "0"
    /// 统计用：找了几次相关视频、几次空着回来
    @ObservationIgnored private(set) var counts: [String: Int] = [:]

    var status: String {
        relatedShown + followShown == 0 ? "" : "本次已混入相关 \(relatedShown) 条、关注 \(followShown) 条"
    }

    nonisolated static func isPicture(_ a: DYAweme) -> Bool { a.live == nil && !a.images.isEmpty && a.isAd != true }
    nonisolated static func isShort(_ a: DYAweme) -> Bool {
        a.live == nil && a.images.isEmpty && a.isAd != true && a.play != nil && a.duration > 0 && a.duration <= maxSeconds
    }

    // MARK: 记下喜欢什么

    /// 点赞、收藏算明确喜欢（strong），优先拿去找；看完的排在后面。
    /// 照着别的视频找来的，光看完不再接着找，不然会越刷越窄。
    /// auto：自动连播放完的，排在自己选着看完的后面
    func interest(_ item: DYAweme?, strong isStrong: Bool, auto: Bool = false) {
        // 手机端匿名实验放的，不拿去找相关的
        guard let item, !item.isTrial, !usedSeeds.contains(item.id) else { return }
        if Self.isPicture(item) {
            guard DYPictureMix.current != .off, pictureMisses < 3 else { return }
            pictureSeeds.insert(item.id)
        } else if !Self.isShort(item) { return }
        if isStrong {
            weak.removeAll { $0 == item.id }
            Self.push(item.id, to: &strong)
        } else if !strong.contains(item.id), (placed[item.id] ?? "").isEmpty {
            if auto, !weak.isEmpty {
                if !weak.contains(item.id), weak.count < Self.seedCap { weak.insert(item.id, at: 0) }
            } else {
                Self.push(item.id, to: &weak)
            }
        }
    }

    /// 找到一批后至少隔几秒再找：本地推荐每批只用两条，不用找那么勤
    @ObservationIgnored var pace = 15.0
    var wantsOld: Bool { old.isEmpty }
    func offer(_ id: String) {
        guard !usedSeeds.contains(id), !old.contains(id) else { return }
        old.append(id)
    }

    private static func push(_ id: String, to list: inout [String]) {
        list.removeAll { $0 == id }
        list.append(id)
        if list.count > seedCap { list.removeFirst() }
    }

    private func nextSeed() -> String? {
        guard let id = (lastWasOld ? nil : old.popLast()) ?? strong.popLast() ?? weak.popLast() ?? old.popLast() else { return nil }
        lastWasOld.toggle()
        usedSeeds.insert(id)
        return id
    }

    /// 标了不感兴趣：和它一起找来的也不要了
    func disliked(_ id: String) {
        strong.removeAll { $0 == id }
        weak.removeAll { $0 == id }
        guard let seed = placed[id], !seed.isEmpty else { return }
        related.removeAll { $0.seed == seed }
        pictures.removeAll { $0.seed == seed }
    }

    // MARK: 穿插

    /// added 是刚排进列表的推荐，返回穿插好的。列表第一条不混；手头没有合适的就原样返回。
    func weave(_ added: [DYAweme], after existing: [DYAweme], excluding queued: Set<String>,
               level: DYShortMixLevel = .current, allow: @MainActor ([DYAweme]) -> [DYAweme]) -> [DYAweme] {
        guard level != .off, !added.isEmpty else { return added }
        let step = Double(level.perTen) / Double(10 - level.perTen)
        var have = queued.union(existing.map(\.id)).union(added.map(\.id))
        var tail = Array(existing.suffix(3))
        var out: [DYAweme] = []
        let every = DYPictureMix.current.every(liking: 0)
        var since = Array(existing.suffix(20).reversed()).firstIndex { !$0.images.isEmpty } ?? 20
        for (i, item) in added.enumerated() {
            out.append(item)
            tail.append(item)
            since = item.images.isEmpty ? since + 1 : 0
            if every < 100, since >= every - 1, existing.count + out.count > 2 {
                pictures.removeAll { have.contains($0.item.id) || allow([$0.item]).isEmpty }
                if !pictures.isEmpty {
                    let p = pictures.removeFirst()
                    placed[p.item.id] = p.seed
                    have.insert(p.item.id)
                    out.append(p.item)
                    tail.append(p.item)
                    since = 0
                    continue
                }
            }
            credit = min(credit + step, 1 + step)
            guard credit >= 1 - 1e-9 else { continue }
            // 前后挨着的几条不能是同一个作者
            let near = tail.suffix(3) + added.dropFirst(i + 1).prefix(1)
            guard let pick = take(have: have, near: Set(near.compactMap(\.author.uid)), allow: allow) else { continue }
            credit -= 1
            have.insert(pick.id)
            out.append(pick)
            tail.append(pick)
        }
        return out
    }

    /// 相关和关注轮着来，这一种没有就用另一种
    private func take(have: Set<String>, near: Set<String>, allow: @MainActor ([DYAweme]) -> [DYAweme]) -> DYAweme? {
        related.removeAll { have.contains($0.item.id) || allow([$0.item]).isEmpty }
        follow.removeAll { have.contains($0.id) || allow([$0]).isEmpty }
        func fits(_ a: DYAweme) -> Bool { a.author.uid.map { !near.contains($0) } ?? true }
        for useFollow in [!lastWasFollow, lastWasFollow] {
            if useFollow {
                guard let i = follow.firstIndex(where: fits) else { continue }
                let item = follow.remove(at: i)
                placed[item.id] = ""
                followShown += 1
                lastWasFollow = true
                return item
            }
            // 尽量别连着两条都是照同一个视频找来的
            guard let i = related.firstIndex(where: { fits($0.item) && $0.seed != lastSeed })
                    ?? related.firstIndex(where: { fits($0.item) }) else { continue }
            let c = related.remove(at: i)
            placed[c.item.id] = c.seed
            lastSeed = c.seed
            relatedShown += 1
            lastWasFollow = false
            return c.item
        }
        return nil
    }

    // MARK: 给本地推荐当候选（用本地推荐时不走上面的穿插）

    /// 网页推荐里这条是哪来的（统计用）
    func origin(_ id: String) -> String {
        guard let seed = placed[id] else { return "web" }
        return seed.isEmpty ? "follow" : "related"
    }

    /// 照着同一条找来的几乎全是同一类，每条最多拿 perSeed 个，剩下的不要了
    func drainRelated(_ n: Int, perSeed: Int = 4) -> [(DYAweme, String)] {
        var out: [(DYAweme, String)] = [], count: [String: Int] = [:]
        while out.count < n, !related.isEmpty {
            let c = related.removeFirst()
            guard count[c.seed, default: 0] < perSeed else { continue }
            count[c.seed, default: 0] += 1
            out.append((c.item, c.seed))
        }
        if let last = out.last?.1, count[last] == perSeed { related.removeAll { $0.seed == last } }
        for (a, seed) in out { placed[a.id] = seed }
        return out
    }

    /// 图文和它是照着哪条找来的（关注的人发的是空串）；照着同一条找来的最多拿 2 条
    func drainPictures(_ n: Int) -> [(DYAweme, String)] {
        var out: [(DYAweme, String)] = [], count: [String: Int] = [:]
        while out.count < n, !pictures.isEmpty {
            let c = pictures.removeFirst()
            guard c.seed.isEmpty || count[c.seed, default: 0] < 2 else { continue }
            count[c.seed, default: 0] += 1
            placed[c.item.id] = c.seed
            out.append((c.item, c.seed))
        }
        return out
    }

    private func keepPictures(_ items: [DYAweme], seed: String, seen: (String) -> Bool) {
        guard DYPictureMix.current != .off else { return }
        let have = Set(pictures.map(\.item.id))
        let good = items.filter { Self.isPicture($0) && $0.id != seed && !seen($0.id) && placed[$0.id] == nil && !have.contains($0.id) }
        pictures = Array((pictures + good.map { Candidate(item: $0, seed: seed) }).suffix(30))
        counts[seed.isEmpty ? "follow_pics" : "related_pics", default: 0] += good.count
    }

    func drainFollow(_ n: Int) -> [DYAweme] {
        let out = Array(follow.prefix(max(0, n)))
        follow.removeFirst(out.count)
        for a in out { placed[a.id] = "" }
        return out
    }

    // MARK: 备货

    /// 换条时调用。手头够用就什么都不做；没取到就越等越久，不反复去试
    func refill(_ bridge: DouyinBridge, now: Date = Date(), level: DYShortMixLevel = .current,
                seen: (String) -> Bool = DYFeedModel.isSeen) async {
        guard level != .off, !running else { return }
        running = true
        let gen = generation
        defer { if gen == generation { running = false } }

        if follow.count < 3, now >= followAfter {
            do {
                let page = try await bridge.followFeed(cursor: followCursor)
                guard gen == generation else { return }
                let have = Set(follow.map(\.id))
                let good = page.items.filter { Self.isShort($0) && !seen($0.id) && placed[$0.id] == nil && !have.contains($0.id) }
                follow += good
                counts["follow_items", default: 0] += good.count
                keepPictures(page.items, seed: "", seen: seen)
                let more = page.hasMore && !page.items.isEmpty && page.cursor != followCursor
                followCursor = more ? page.cursor : "0"
                // 翻到底了：半小时后再从最新的看起
                followAfter = now.addingTimeInterval(more ? 20 : 1800)
                DYLiveModel.log("DDSHORTMIX follow n=\(page.items.count) short=\(good.count) more=\(more)")
            } catch {
                guard gen == generation else { return }
                followAfter = now.addingTimeInterval(600)
                DYLiveModel.log("DDSHORTMIX follow fail \(error.localizedDescription)")
            }
        }

        guard related.count < 4, now >= relatedAfter else { return }
        if strong.isEmpty, weak.isEmpty, old.isEmpty, !triedLikes {
            // 刚打开还没看过什么：从「喜欢」里随便挑几条短的
            triedLikes = true
            let likes = (try? await bridge.myList(.like, cursor: "0"))?.items ?? []
            guard gen == generation else { return }
            for item in likes.filter(Self.isShort).shuffled().prefix(5) where !usedSeeds.contains(item.id) {
                Self.push(item.id, to: &weak)
            }
        }
        guard let seed = nextSeed() else { return }
        let items = (try? await bridge.relatedVideos(seed)) ?? []
        guard gen == generation else { return }
        let have = Set(related.map(\.item.id))
        let good = items.filter { Self.isShort($0) && $0.id != seed && !seen($0.id) && placed[$0.id] == nil && !have.contains($0.id) }
        related += good.map { Candidate(item: $0, seed: seed) }
        counts["related_asked", default: 0] += 1
        counts[items.isEmpty ? "related_empty" : "related_items", default: 0] += items.isEmpty ? 1 : good.count
        keepPictures(items, seed: seed, seen: seen)
        if pictureSeeds.contains(seed) {
            // 图文找不找得到相关的还不一定：空着回来不重试，也不耽误拿视频去找
            pictureMisses = items.isEmpty ? pictureMisses + 1 : 0
            counts[items.isEmpty ? "picture_seed_empty" : "picture_seed_ok", default: 0] += 1
            relatedAfter = now.addingTimeInterval(pace)
            return
        }
        // 抖音常常空着回：这条先排到最后，过会儿再试
        if items.isEmpty { usedSeeds.remove(seed); weak.insert(seed, at: 0) }
        relatedMisses = items.isEmpty ? relatedMisses + 1 : 0
        relatedAfter = now.addingTimeInterval(items.isEmpty ? min(300, 15 * pow(2, Double(relatedMisses))) : pace)
        DYLiveModel.log("DDSHORTMIX related seed=\(seed) n=\(items.count) short=\(good.count) misses=\(relatedMisses)")
    }

    /// 换了账号：上个账号的喜好和关注都不能带过来
    func reset() {
        generation += 1
        running = false
        strong = []; weak = []; old = []; lastWasOld = true; usedSeeds = []; related = []; follow = []; pictures = []; pictureSeeds = []; pictureMisses = 0; placed = [:]
        credit = 0; lastWasFollow = true; lastSeed = ""
        triedLikes = false
        relatedAfter = .distantPast; relatedMisses = 0
        followAfter = .distantPast; followCursor = "0"
        relatedShown = 0; followShown = 0; counts = [:]
    }
}
