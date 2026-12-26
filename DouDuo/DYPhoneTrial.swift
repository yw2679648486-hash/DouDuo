import Foundation
import Observation

/// 手机端推荐（匿名实验）：默认关，用户自己打开才会发请求。
/// 不带登录信息、不带设备编号、不冒充官方 App，拿到的是谁都能看的公开内容，和手机抖音首页的推荐不是一回事。
/// 用途是对照：单独开着它，看还会不会掉登录。
/// 内容不多，很快就只剩重复的：重复、失败、被拒绝都马上停下，改放平时的推荐，过一阵再说。
@MainActor @Observable
final class DYPhoneTrial: DYFeedTrial {
    static let shared = DYPhoneTrial()
    nonisolated static let key = "douyin_phone_trial_v1"
    nonisolated static let title = "手机端推荐（匿名实验）"
    nonisolated static let countKey = "douyin_phone_trial_count_v1"

    /// 攒够几条就先不拿；剩几条时再去拿；连着几次全是重复就算用完；一次最多问几回、一天最多问几回
    nonisolated static let batch = 6, low = 2, misses = 2, perRun = 4, perDay = 30
    nonisolated static let spacing: TimeInterval = 1.5
    /// 用完、没连上停半小时；被拒绝停 6 小时
    nonisolated static let rest: TimeInterval = 30 * 60, refused: TimeInterval = 6 * 3600

    enum Why: String { case usedUp, failed, refused, daily }
    enum Phase: Equatable {
        case off, idle, loading, giving
        /// 停下了，现在放的是平时的推荐，到点才会再问
        case resting(Why, until: Date)
    }
    typealias Fetch = @MainActor () async -> (http: Int, body: Data)

    private(set) var phase = Phase.off
    /// 这次打开以后：拿到几条不重复的、放了几条、问了几回
    private(set) var got = 0
    private(set) var given = 0
    private(set) var asked = 0

    @ObservationIgnored private var stock: [DYAweme] = []
    /// 拿到过的、放出去过的
    @ObservationIgnored private var known: Set<String> = []
    @ObservationIgnored private var used: Set<String> = []
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var epoch = 0
    @ObservationIgnored private let fetch: Fetch
    @ObservationIgnored private let online: @MainActor () -> Bool
    @ObservationIgnored private let now: @MainActor () -> Date
    @ObservationIgnored private let wait: @MainActor (TimeInterval) async -> Void
    @ObservationIgnored private let seen: (String) -> Bool
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let log: DYCheckLog

    init(fetch: Fetch? = nil, online: (@MainActor () -> Bool)? = nil, now: @escaping @MainActor () -> Date = { Date() },
         wait: @escaping @MainActor (TimeInterval) async -> Void = { try? await Task.sleep(for: .seconds($0)) },
         seen: ((String) -> Bool)? = nil, defaults: UserDefaults = .standard, log: DYCheckLog? = nil) {
        self.fetch = fetch ?? { await DYPhoneClient.shared.page() }
        self.online = online ?? { DYPhoneClient.online }
        self.now = now
        self.wait = wait
        self.seen = seen ?? { DYFeedModel.isSeen($0) }
        self.defaults = defaults
        self.log = log ?? .shared
        phase = defaults.bool(forKey: Self.key) ? .idle : .off
    }

    var active: Bool { defaults.bool(forKey: Self.key) }

    // MARK: 给推荐列表用的（DYFeedTrial）

    /// 手头不够就去拿。拿到第一批就回来，后面的接着在后台攒
    func prepare() async {
        start()
        // 最多等 5 秒，免得它没连上时推荐也跟着干等
        for _ in 0..<150 where task != nil && stock.isEmpty && active { try? await Task.sleep(for: .milliseconds(33)) }
    }

    func take(_ n: Int, have: Set<String>) -> [DYAweme] {
        guard active, n > 0 else { return [] }
        var out: [DYAweme] = []
        while out.count < n, !stock.isEmpty {
            let a = stock.removeFirst()
            if have.contains(a.id) || seen(a.id) { continue }
            out.append(a)
            used.insert(a.id)
        }
        given += out.count
        if stock.count <= Self.low { start() }
        refresh()
        return out
    }

    /// 排了又收回来的，下次先放
    func putBack(_ items: [DYAweme]) {
        guard active, !items.isEmpty else { return }
        stock = items + stock
        for a in items { used.remove(a.id) }
        given = max(0, given - items.count)
        refresh()
    }

    // MARK: 开关

    func turnedOn() {
        guard active else { return }
        log.add(.phone, "feed", .on, now: now())
        got = 0; given = 0; asked = 0
        phase = .idle
        refresh()
    }

    /// 关掉：正在问的不要了，手头的扔掉，之后一个请求都不发
    func turnedOff() {
        epoch += 1
        task?.cancel()
        task = nil
        stock = []
        known = used
        phase = .off
        log.add(.phone, "feed", .off, now: now())
    }

    // MARK: 去拿

    private struct Saved { var day = 0.0, count = 0.0, until = 0.0, why = "" }
    private var saved: Saved {
        get {
            let d = defaults.dictionary(forKey: Self.countKey) ?? [:]
            return Saved(day: d["day"] as? Double ?? 0, count: d["count"] as? Double ?? 0, until: d["until"] as? Double ?? 0, why: d["why"] as? String ?? "")
        }
        set { defaults.set(["day": newValue.day, "count": newValue.count, "until": newValue.until, "why": newValue.why], forKey: Self.countKey) }
    }
    private var today: Double { (now().timeIntervalSince1970 / 86400).rounded(.down) }

    /// 还停着：为什么、到什么时候。重开 App 也接着算
    private var resting: (why: Why, until: Date)? {
        let s = saved, t = now().timeIntervalSince1970
        // 时间被往回调过就不认了，免得一直停着
        if s.until > t, s.until - t <= Self.refused { return (Why(rawValue: s.why) ?? .failed, Date(timeIntervalSince1970: s.until)) }
        if s.day == today, s.count >= Double(Self.perDay) { return (.daily, Date(timeIntervalSince1970: (today + 1) * 86400)) }
        return nil
    }

    private func rest(_ why: Why) {
        var s = saved
        s.until = now().timeIntervalSince1970 + (why == .refused ? Self.refused : Self.rest)
        s.why = why.rawValue
        saved = s
    }

    private func start() {
        guard active, task == nil, stock.count <= Self.low, resting == nil, online() else { return refresh() }
        let me = epoch
        phase = .loading
        task = Task { @MainActor in
            await run(me)
            guard me == epoch else { return }
            task = nil
            refresh()
        }
    }

    private func run(_ me: Int) async {
        var repeats = 0
        for i in 0..<Self.perRun {
            if i > 0 { await wait(Self.spacing) }
            // 等的时候可能关掉了、断网了、今天的次数用完了
            guard me == epoch, active, resting == nil, online() else { return }
            var s = saved
            s = Saved(day: today, count: s.day == today ? s.count + 1 : 1, until: s.until, why: s.why)
            saved = s
            asked += 1
            log.add(.phone, "feed", .asked, now: now())
            let answer = await fetch()
            guard me == epoch, active else { return }
            guard answer.http == 200 else {
                let no = [401, 403, 429].contains(answer.http)
                rest(no ? .refused : .failed)
                return log.add(.phone, "feed", http: answer.http, .fallback, now: now())
            }
            let page = DYPhoneParser.parse(answer.body)
            guard page.code == 0, !page.items.isEmpty else {
                rest(page.code == nil || page.code == 0 ? .failed : .refused)
                return log.add(.phone, "feed", http: 200, code: page.code, .fallback, now: now())
            }
            let fresh = page.items.filter { !known.contains($0.id) && !seen($0.id) }
            for a in page.items { known.insert(a.id) }
            stock += fresh
            got += fresh.count
            repeats = fresh.isEmpty ? repeats + 1 : 0
            log.add(.phone, "feed", http: 200, code: 0, fresh.isEmpty ? .repeated : .got, count: fresh.count, now: now())
            if repeats >= Self.misses {
                rest(.usedUp)
                return log.add(.phone, "feed", .fallback, now: now())
            }
            if stock.count >= Self.batch { return }
        }
    }

    /// 界面上写的状态：手头有就是在放；没有而且停着，就是已经回退
    private func refresh() {
        let next: Phase
        if !active { next = .off }
        else if !stock.isEmpty { next = .giving }
        else if task != nil { next = .loading }
        else if let r = resting { next = .resting(r.why, until: r.until) }
        else { next = .idle }
        if next != phase { phase = next }
    }

    // MARK: 给人看的

    func status(base: String) -> String {
        let count = asked > 0 || given > 0 ? "这次匿名拿到 \(got) 条不重复的，已排 \(given) 条。" : ""
        switch phase {
        case .off: return "默认关，关着时一个请求都不发"
        case .idle: return count + "回到推荐页往下刷就开始"
        case .loading: return count + "正在匿名取手机端内容"
        case .giving: return count + "现在先放手机端匿名内容，放完接着放「\(base)」"
        case .resting(let why, let until):
            let f = DateFormatter()
            f.locale = Locale(identifier: "zh_CN")
            f.dateFormat = Calendar.current.isDate(until, inSameDayAs: now()) ? "HH:mm" : "M月d日 HH:mm"
            return count + Self.reason(why) + "，现在放的是「\(base)」，\(f.string(from: until)) 后再试"
        }
    }

    static func reason(_ why: Why) -> String {
        switch why {
        case .usedUp: "手机端内容用完了（再拿都是重复的）"
        case .failed: "手机端没取到内容"
        case .refused: "手机端拒绝了匿名读取"
        case .daily: "今天的 \(perDay) 次请求用完了"
        }
    }

    /// 状态变成「停下」时在推荐页提示一句
    static func notice(from old: Phase, to new: Phase, base: String) -> String? {
        guard case .resting(let why, _) = new, old != .off else { return nil }
        if case .resting = old { return nil }
        return reason(why) + "，接着放「\(base)」"
    }
}

/// 手机端公开接口的回答 → 推荐列表。只取放视频要用的几项；广告、直播、图文、没有地址的都不要
enum DYPhoneParser {
    static func parse(_ data: Data) -> (code: Int?, items: [DYAweme]) {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return (nil, []) }
        var used: Set<String> = []
        let items = (root["aweme_list"] as? [[String: Any]] ?? []).compactMap(item).filter { used.insert($0.id).inserted }
        return (int(root["status_code"]), items)
    }

    private static func int(_ v: Any?) -> Int? { (v as? NSNumber)?.intValue ?? (v as? String).flatMap(Int.init) }
    private static func num(_ v: Any?) -> Double { (v as? NSNumber)?.doubleValue ?? (v as? String).flatMap(Double.init) ?? 0 }
    private static func text(_ v: Any?) -> String? { (v as? String).flatMap { $0.isEmpty ? nil : $0 } }
    private static func blank(_ v: Any?) -> Bool { v == nil || v is NSNull || (v as? String)?.isEmpty == true }
    private static func links(_ v: Any?) -> [String] {
        ((v as? [String: Any])?["url_list"] as? [String] ?? []).filter { $0.hasPrefix("https://") || $0.hasPrefix("http://") }
    }
    /// 先用会跳转的地址：直连节点的地址有时限，也常被拒
    private static func pick(_ list: [String]) -> String? { list.first { $0.contains("/aweme/v1/play/") } ?? list.first }

    private static func item(_ a: [String: Any]) -> DYAweme? {
        guard let id = text(a["aweme_id"]), id.allSatisfy(\.isNumber), let v = a["video"] as? [String: Any],
              a["is_ads"] as? Bool != true, blank(a["raw_ad_data"]), blank(a["cell_room"]),
              (a["images"] as? [Any])?.isEmpty ?? true else { return nil }
        let play = links(v["play_addr"]), width = num(v["width"]), height = num(v["height"]), ms = num(v["duration"])
        guard let main = pick(play), ms > 0 else { return nil }
        // 档位：只要 mp4、iPhone 解得开的（末位 _2 是字节自研编码，有声没画面），弱网档不要
        var best: [Int: (rate: Double, url: String)] = [:], avc: [Int: String] = [:], hevc: [Int: String] = [:]
        var rates: [Int: [Bool: Double]] = [:]
        for r in v["bit_rate"] as? [[String: Any]] ?? [] {
            guard let addr = r["play_addr"] as? [String: Any], let url = pick(links(addr)) else { continue }
            let name = r["gear_name"] as? String ?? "", format = r["format"] as? String ?? "mp4", is265 = int(r["is_h265"]) == 1
            let p = Int(min(num(addr["width"]), num(addr["height"])))
            guard p > 0, format == "mp4", !name.hasSuffix("_2"), !name.contains("lower"), !name.contains("adapt_lowest") else { continue }
            let rate = num(r["bit_rate"]) * (is265 ? 1.4 : 1)
            if rate > best[p]?.rate ?? -1 { best[p] = (rate, url) }
            if rate > rates[p]?[is265] ?? -1 {
                rates[p, default: [:]][is265] = rate
                if is265 { hevc[p] = url } else { avc[p] = url }
            }
        }
        if let h = v["play_addr_h264"] as? [String: Any], let url = pick(links(h)) {
            let p = Int(min(num(h["width"]), num(h["height"])))
            if p > 0, avc[p] == nil { avc[p] = url; if best[p] == nil { best[p] = (0, url) } }
        }
        let gears = best.keys.sorted(by: >).map { DYAweme.Gear(res: $0, url: best[$0]!.url, avc: avc[$0], hevc: hevc[$0]) }
        let s = a["statistics"] as? [String: Any] ?? [:], who = a["author"] as? [String: Any] ?? [:], music = a["music"] as? [String: Any] ?? [:]
        let topics = (a["text_extra"] as? [[String: Any]] ?? []).compactMap { text($0["hashtag_name"]) }
        var used: Set<String> = []
        var out = DYAweme(
            id: id, desc: a["desc"] as? String ?? "", width: width, height: height, duration: ms / 1000,
            play: gears.first?.url ?? main, cover: links(v["origin_cover"]).first ?? links(v["cover"]).first, images: [],
            author: .init(name: text(who["nickname"]) ?? "", avatar: links(who["avatar_thumb"]).first, secUid: text(who["sec_uid"]), uid: text(who["uid"])),
            stats: .init(digg: int(s["digg_count"]) ?? 0, comment: int(s["comment_count"]) ?? 0, collect: int(s["collect_count"]) ?? 0, share: int(s["share_count"]) ?? 0),
            music: text(music["title"]) ?? "", isCollect: nil)
        out.playAlt = play.first { !$0.contains("/aweme/v1/play/") }
        out.gears = gears.isEmpty ? nil : gears
        out.awemeType = int(a["aweme_type"]) ?? 0
        let made = num(a["create_time"])
        out.publishedAt = made > 0 ? made : nil
        out.publicationCityCode = text(a["city"])
        out.publicationCountry = text(a["region"])
        out.hashtagNames = topics.filter { used.insert($0).inserted }
        out.categories = (a["video_tag"] as? [[String: Any]])?.sorted { num($0["level"]) < num($1["level"]) }.compactMap { text($0["tag_name"]) }.prefix(3).map { $0 }
        out.phoneTrial = true
        return out
    }
}
