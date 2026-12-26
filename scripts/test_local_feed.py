#!/usr/bin/env python3
"""本地推荐：编译真实的 DYTaste / DYLocalFeed / DYShortMix 和推荐列表模型 DYFeedModel，
用一个有固定口味的假用户刷几百条，看有没有越推越准、会不会越刷越窄。不碰网络。"""
import concurrent.futures, pathlib, shutil, subprocess, sys, tempfile
ROOT = pathlib.Path(__file__).resolve().parent.parent
R = ROOT / "DouDuo"
read = lambda n: (R / n).read_text(encoding="utf-8")
f = read("DouyinFeedView.swift")
MODEL = f[f.index("struct DYAweme:"):f.index("/// 点赞/收藏的结果")] + f[f.index("@MainActor\nfinal class DYFeedModel"):f.index("private struct DYFeedHostFrameKey")]
STUBS = r'''
import Foundation
#if canImport(SwiftUI)
import SwiftUI
import Combine
#else
protocol ObservableObject: AnyObject {}
@propertyWrapper struct Published<T> { var wrappedValue: T; init(wrappedValue: T) { self.wrappedValue = wrappedValue } }
@propertyWrapper struct AppStorage<T> { var wrappedValue: T; init(wrappedValue: T, _ key: String) { self.wrappedValue = wrappedValue } }
#endif
enum DYVideoFit { static let preferenceKey = "fit" }
enum DYLiveModel { static func log(_ s: String) {} }
enum DYListKind { case like, collect }
enum DYLaunchAutoNext { static let autoNextKey = "douyin_autoplay_v1" }
private extension Double { func clamped(_ lo: Double, _ hi: Double) -> Double { min(max(self, lo), hi) } }
struct Fail: Error {}
typealias Page = (items: [DYAweme], cursor: String, hasMore: Bool)
@MainActor final class DouyinBridge {
    var page: () -> [DYAweme] = { [] }; var pages = 0
    var likes: [DYAweme] = []; var posts: [String: [DYAweme]] = [:]; var askedPosts: [String] = []; var likeCalls = 0
    var related: (String) -> [DYAweme] = { _ in [] }; var follow: [DYAweme] = []
    func fetchFeed() async throws -> (items: [DYAweme], hasMore: Bool) { pages += 1; return (page(), true) }
    func followFeed(cursor: String) async throws -> Page { (follow, "0", false) }
    func myList(_ k: DYListKind, cursor: String) async throws -> Page { likeCalls += 1; if likes.isEmpty { throw Fail() }; return (k == .like ? likes : [], "0", false) }
    func relatedVideos(_ id: String) async throws -> [DYAweme] { related(id) }
    var found: (String, String) throws -> [DYAweme] = { _, _ in [] }; var searched: [String] = []
    func searchGeneral(_ kw: String, offset: String) async throws -> (items: [DYAweme], users: [Int], guide: [String], cursor: String, hasMore: Bool) { searched.append(kw + "@" + offset); return (try found(kw, offset), [], [], "20|sid", true) }
    func userPosts(_ sec: String, cursor: String) async throws -> Page { askedPosts.append(sec); return (posts[sec] ?? [], "0", false) }
}
'''
MAIN = r'''
struct RNG: RandomNumberGenerator { var s: UInt64; mutating func next() -> UInt64 { s &+= 0x9E3779B97F4A7C15; var z = s; z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9; z = (z ^ (z >> 27)) &* 0x94D049BB133111EB; return z ^ (z >> 31) } }
func make(_ id: String, _ c: [String] = [], _ d: Double = 30, by u: String? = nil, digg: Int = 10000, ad: Bool? = nil, topics: [String]? = nil, wide: Bool = false) -> DYAweme {
    var a = DYAweme(id: id, desc: "", width: wide ? 1920 : 1080, height: wide ? 1080 : 1920, duration: d, play: "u", cover: nil, images: [],
        author: .init(name: "n", avatar: nil, secUid: "s" + (u ?? id), uid: u ?? "u" + id), stats: .init(digg: digg, comment: 0, collect: 0, share: 0), music: "", userDigged: nil, isCollect: nil, hashtagNames: topics)
    a.categories = c.isEmpty ? nil : c; a.isAd = ad; return a
}
func pic(_ id: String, _ c: [String] = [], _ topics: [String] = [], title: String = "", n: Int = 6, by u: String? = nil, digg: Int = 10000) -> DYAweme {
    var a = DYAweme(id: id, desc: title, width: 1080, height: 1440, duration: 0, play: nil, cover: nil, images: (0..<n).map { "i\($0)" },
        author: .init(name: "n", avatar: nil, secUid: "s" + (u ?? id), uid: u ?? "u" + id), stats: .init(digg: digg, comment: 0, collect: 0, share: 0), music: "", userDigged: nil, isCollect: nil, hashtagNames: topics)
    a.categories = c.isEmpty ? nil : c; return a
}
struct Blocked: LocalizedError { var errorDescription: String? { "抖音要求验证后才给这页结果，稍后再试" } }
/// 2026-12-25、26 匿名网页推荐里真实的分类和长短（分类, 条数, 其中 3 分钟以上的）
let mixText = "@MIX@"
let kinds = mixText.split(separator: ";").map { row -> (c: [String], n: Int, long: Double) in
    let p = row.split(separator: ","); return (p[0].split(separator: "/").map(String.init), Int(p[1])!, Double(p[2])! / Double(p[1])!) }
@MainActor final class World {
    var rng: RNG; var n = 0; var kind: [String: [String]] = [:]
    func hit() -> Double { Double.random(in: 0..<1, using: &rng) }
    init(_ s: UInt64) { rng = RNG(s: s) }
    func one(_ k: (c: [String], n: Int, long: Double)? = nil, by: String? = nil) -> DYAweme {
        n += 1
        var r = Int.random(in: 0..<kinds.reduce(0) { $0 + $1.n }, using: &rng), kind = kinds[0]
        for x in kinds { r -= x.n; if r < 0 { kind = x; break } }
        let c = k ?? kind
        let long = Double.random(in: 0..<1, using: &rng) < c.long
        return make("v\(n)", c.c, long ? .random(in: 200...1500, using: &rng) : .random(in: 8...80, using: &rng),
                    by: by ?? "u\(Int.random(in: 0..<4000, using: &rng))", digg: Int(pow(10, Double.random(in: 3...6, using: &rng))))
    }
}
/// 假用户的时间是模拟的，挑视频时也得用同一个时间，不然同一个种子每次跑出来都不一样
@MainActor final class SimPlanner: DYFeedPlanner {
    let feed: DYLocalFeed; var now: Date
    init(_ feed: DYLocalFeed, _ now: Date) { self.feed = feed; self.now = now }
    var active: Bool { feed.active }
    var ahead: Int { feed.ahead }
    func needsMore(_ pool: Int) -> Bool { feed.needsMore(pool) }
    func fetched(_ n: Int) { feed.fetched(n) }
    func takeChange() -> Bool { feed.takeChange() }
    func selectedPicture(_ id: String) -> Bool { feed.selectedPicture(id) }
    func arrange(_ pool: [DYAweme], after existing: [DYAweme], count: Int, allow: @MainActor ([DYAweme]) -> [DYAweme]) -> [DYAweme] {
        feed.arrange(pool, after: existing, count: count, now: now, level: .current, allow: allow)
    }
    func placed(_ items: [DYAweme], how: DYFeedShot.Way, wideOnly: Bool) { feed.placed(items, how: how, wideOnly: wideOnly) }
    func unplaced(_ items: [DYAweme]) { feed.unplaced(items) }
}
struct Person { var loves: Set<String>; var hates: Set<String>
    func feel(_ a: DYAweme) -> Double { let c = a.categories ?? []; return c.contains(where: loves.contains) ? 1 : c.contains(where: hates.contains) ? -1 : 0 } }
@main struct T { @MainActor static func main() async {
    setvbuf(stdout, nil, _IONBF, 0)
    func check(_ ok: Bool, _ m: String) { print((ok ? "PASS " : "FAIL ") + m); if !ok { exit(1) } }
    let t0 = Date(timeIntervalSince1970: 1_798_000_000), all: @MainActor ([DYAweme]) -> [DYAweme] = { $0 }
    let tmp = URL(fileURLWithPath: CommandLine.arguments[1])
    func at(_ m: Double) -> Date { t0.addingTimeInterval(m * 60) }

    do {
        let testItem = make("target", ["音乐", "乐器"], 30)
        var normal = DYTaste(), idle = DYTaste(), skipped = DYTaste()
        for j in 0..<40 {
            let x = make("p\(j)", ["风景", "城市"], 30)
            idle.watch(x, played: 30, finished: true, auto: true, now: at(Double(j)))
            skipped.watch(x, played: 1, finished: false, now: at(Double(j)))
        }
        let a = normal.watch(testItem, played: 24, finished: false, now: at(41))!
        let b = idle.watch(testItem, played: 24, finished: false, now: at(41))!
        let c = skipped.watch(testItem, played: 3, finished: false, now: at(41))!
        print("PROBE normal24=\(a) afterAuto24=\(b) afterSkips3=\(c) seed3=\(skipped.loved?.contains { $0.id == testItem.id } == true)")
    }

    do {
        let item = make("focus", ["音乐", "乐器"], 30)
        var passive = DYTaste(), quick = DYTaste(), ref = DYTaste()
        for j in 0..<40 {
            let x = make("s\(j)", ["美食", "做饭"], 30)
            passive.watch(x, played: 30, finished: true, auto: true, now: at(Double(j)))
            quick.watch(x, played: 1, finished: false, now: at(Double(j)))
        }
        let normal = ref.watch(item, played: 24, finished: false, now: at(41))!
        let resumed = try! JSONDecoder().decode(DYTaste.self, from: JSONEncoder().encode(passive))
        var after = resumed
        check(after.watch(item, played: 24, finished: false, now: at(41)) == normal && normal > 0, "连播后重启，手动观看仍使用独立基准")
        check((passive.loved ?? []).isEmpty, "自动播放不单独记入长期喜欢列表")
        check(passive.watch(item, played: 30, finished: true, auto: true, now: at(41)) == 0, "持续自动完播归于中性")
        check(quick.watch(item, played: 3, finished: false, now: at(41)) == 0 && (quick.loved ?? []).isEmpty, "连续秒划后的短暂停留不当成喜欢")
        quick.act(item, .like, now: at(42))
        check(quick.loved?.contains { $0.id == item.id } == true, "短看后主动点赞仍能表达喜欢")
        check(quick.watch(make("tiny", ["音乐","短音频"], 3), played: 3, finished: true, now: at(43))! > 0, "超短视频看完不按早划处理")
        var legacy = try! JSONSerialization.jsonObject(with: JSONEncoder().encode(quick)) as! [String:Any]
        legacy.removeValue(forKey: "autoFractions")
        legacy["fractions"] = Array(repeating: Array(repeating: 1.0, count: 40), count: 5)
        var migrated = try! JSONDecoder().decode(DYTaste.self, from: JSONSerialization.data(withJSONObject: legacy))
        check(migrated.stats == quick.stats && migrated.watched == quick.watched && migrated.loved == quick.loved, "175 旧偏好、计数和收藏种子可读")
        check(migrated.watch(item, played: 24, finished: false, now: at(44)) == normal && migrated.loved == quick.loved, "旧混合基线仅在第一次观看时重建")
    }
    do {
        let x = make("back", ["音乐","钢琴"], 60)
        let f = DYLocalFeed(directory: tmp.appendingPathComponent("replay-check"), account: { "tester" })
        f.watched(x, played: 2, finished: true, now: t0)
        check(f.taste.watched == 0 && f.taste.loved == nil, "只记录两秒就到片尾，跳过这次学习")
        f.watched(x, played: 60, finished: true, now: at(1))
        let before = f.taste
        f.watched(x, played: 0.5, finished: false, now: at(2))
        check(before == f.taste, "划回刚看完的视频停半秒不追加负反馈")
        f.watched(make("new", ["体育","跑步"], 60), played: 0.5, finished: false, now: at(3))
        check(f.taste.watched == before.watched + 1, "新视频的真实快划照常学习")
        var seek = DYTaste()
        check(seek.watch(x, played: 2, finished: true, now: t0) == nil && seek.watched == 0, "学习层独立排除异常片尾")
        var normal = DYTaste()
        check(seek.watch(x, played: 20, finished: true, now: t0) == normal.watch(x, played: 20, finished: false, now: t0), "看三分之一到片尾按实际时长学习")
    }
    // —— 喜好怎么记 ——
    var t = DYTaste()
    let cat = ["萌宠", "宠物猫", "猫vlog"], film = ["影视", "影视剪辑", "电影剪辑"]
    check(t.watch(make("a", cat, 20), played: 40, finished: true, now: t0)! > 0.7, "看两遍 = 很喜欢")
    check(t.watch(make("b", film, 20), played: 1, finished: false, now: t0)! < -0.8, "刚出来就划走 = 不喜欢")
    check(t.watch(make("c", cat, 20), played: 0, finished: false, now: t0) == nil && t.watch(make("d", cat, 20, ad: true), played: 20, finished: true, now: t0) == nil, "没放起来的、广告不算")
    check((0.2...0.45).contains(t.score(make("x", cat), now: t0)) && (-0.45 ... -0.2).contains(t.score(make("y", film), now: t0)), "同类的跟着加减分，但只看一条不会加减太多，划走一条也不至于整类不推")
    check(t.score(make("z", ["萌宠", "宠物狗", "狗狗"]), now: t0) > 0.05 && t.score(make("z", ["萌宠", "宠物狗", "狗狗"]), now: t0) < t.score(make("x", cat), now: t0), "没看过的小类先按大类猜，分数低一些")
    check(abs(t.score(make("w", ["美食", "做饭", "家常菜"]), now: t0)) < 1e-9, "没见过的说不准")
    var len = DYTaste()
    let l1 = len.watch(make("a", cat, 600), played: 120, finished: false, now: t0)!, l2 = len.watch(make("b", film, 30), played: 6, finished: false, now: t0)!
    check(l1 >= 0.5 && l2 < 0, "同样看两成：10 分钟的算喜欢，半分钟的不算")
    var auto = DYTaste()
    for i in 0..<60 { auto.watch(make("a\(i)", [["萌宠", "宠物猫"], ["影视", "剪辑"]][i % 2], 20), played: 20, finished: true, now: at(Double(i))) }
    let r = auto.watch(make("aa", ["萌宠", "宠物猫"], 20), played: 20, finished: true, now: at(60))!
    check(abs(r) < 0.15, "开着自动连播条条放完：不当成条条喜欢")
    var hand = DYTaste(), self2 = DYTaste()
    hand.watch(make("a", cat, 20), played: 20, finished: true, now: t0); self2.watch(make("a", cat, 20), played: 20, finished: true, auto: true, now: t0)
    let hs = hand.score(make("x", cat), now: t0), as2 = self2.score(make("x", cat), now: t0)
    print("  看完一条后同类加分：手动划走 \(String(format: "%.3f", hs))，自动连播切走 \(String(format: "%.3f", as2))，是手动的 \(Int(as2 / hs * 100))%")
    check(as2 > 0 && as2 < hs * 0.9 && as2 > hs * 0.65, "自动连播切走的，喜好调得小一点，但不会小很多")
    var act = DYTaste(); act.act(make("a", cat, by: "me"), .like, now: t0)
    let s0 = act.score(make("x", cat), now: t0), s1 = act.score(make("x", cat), now: at(180)), s2 = act.score(make("x", cat), now: at(28 * 1440))
    check(s0 > s1 && s1 > s2 && s2 > 0, "刚点的赞影响最大，慢慢淡下去")
    act.act(make("b", cat), .dislike, now: t0)
    check(act.score(make("x", cat), now: t0) < 0, "一次不感兴趣盖过一次点赞")
    var fo = DYTaste(); fo.follow("me", now: t0)
    check(fo.score(make("x", cat, by: "me"), now: t0) > 0.3 && fo.score(make("x", cat), now: t0) == 0, "关注只给这个作者加分")
    var bored = DYTaste(), fair = DYTaste()
    for i in 0..<3 { bored.act(make("l\(i)", cat), .like, now: t0); fair.act(make("l\(i)", cat), .like, now: t0) }
    for i in 0..<4 { bored.watch(make("s\(i)", cat, 20), played: 1, finished: false, tired: true, now: t0); fair.watch(make("s\(i)", cat, 20), played: 1, finished: false, now: t0) }
    check(bored.liking(of: "2:宠物猫", now: t0) > fair.liking(of: "2:宠物猫", now: t0) + 0.1, "连着推太多才划走的，不当成不喜欢这一类")
    var keepers = DYTaste()
    keepers.act(make("old", film, 30), .like, now: t0)
    for i in 0..<40 { keepers.act(make("n\(i)", cat, 30), .like, now: t0) }
    check(keepers.loved!.filter { $0.type == "2:宠物猫" }.count == 6 && keepers.loved!.contains { $0.id == "old" }, "喜欢过的按类型留着，一种类型刷得再多也挤不掉别的")
    var many = DYTaste()
    for i in 0..<600 { many.watch(make("m\(i)", ["一", "二\(i)", "三\(i)"], 20), played: 10, finished: false, now: at(Double(i))) }
    check(many.stats.count <= DYTaste.keep + 104, "记录不会无限变大")
    check(try! JSONDecoder().decode(DYTaste.self, from: JSONEncoder().encode(t)) == t, "能存能读")

    // —— 挑 ——
    UserDefaults.standard.set("local", forKey: DYFeedSource.key)
    DYShortMix.shared.reset()
    do {
        let slow = DYLocalFeed(directory: tmp, account: { "slow" })
        let one = make("single", cat, 20)
        slow.watched(one, played: 20, finished: true, now: t0)
        let step = slow.taste.score(make("peer", cat, 20), now: t0)
        check(step > 0 && step < 0.11 && !slow.canSuggestRelated(one, auto: false, now: t0), "一次长看只弱加分，不立刻扩展相关推荐")
        let similar = (0..<12).map { make("similar\($0)", cat, 20) }
        let other = (0..<12).map { make("alt\($0)", ["类\($0)","小\($0)"], 20) }
        let pick = slow.arrange(similar + other, after: [one], count: 10, now: t0, level: .normal, seen: { _ in false }, allow: all)
        check(!pick.prefix(9).contains { $0.id.hasPrefix("similar") }, "候选充足时，偶然长看后九条不再紧跟同一小类")
        for j in 0..<6 { slow.watched(make("long\(j)", cat, 20), played: 22, finished: true, now: at(Double(j + 1))) }
        check(slow.taste.score(make("peer", cat, 20), now: at(7)) > step * 2 && slow.canSuggestRelated(one, auto: false, now: at(7)), "多次长看后可以逐步获得相关内容")
        check(!slow.canSuggestRelated(one, auto: true, now: at(7)), "连播放完不会触发新的相关推荐")
        let albums = DYLocalFeed(directory: tmp, account: { "prefersPictures" })
        for j in 0..<4 { albums.act(pic("like\(j)", ["二次元"], ["动漫"]), .like, now: t0) }
        let fav = pic("want", ["二次元"], ["动漫"], digg: 305)
        let hot = pic("hot", ["生活"], ["无关"], digg: 1000000)
        let previous = (0..<3).map { pic("prev\($0)", ["美食"], ["烹饪"]) } + other
        let choices = albums.arrange([hot, fav] + similar, after: previous, count: 1, now: t0, level: .normal, mix: .auto, seen: { _ in false }, allow: all)
        check(choices.first?.id == fav.id, "个人偏好的图文优先于无关热门图文，旧探索位不反客为主")
        let muted = albums.arrange([fav,hot] + similar, after: previous, count: 4, now: t0, level: .normal, mix: .off, seen: { _ in false }, allow: all)
        check(!muted.contains { $0.isPicture }, "图文关闭时连后备候选也不残留")
        let pin = DYFeedModel(defaults: UserDefaults(suiteName: "local-album-limit")!)
        DYFeedModel.planner = albums
        pin.portraitMix = true
        let landscape = make("wide-only", ["旅行"], 18, wide: true)
        pin.pool = [landscape, hot]
        pin.topUp(1)
        check(pin.items.isEmpty && pin.pool.contains { $0.id == hot.id }, "竖屏配额不能把未入选图文直接抽进首页")
        pin.portraitMix = false
        DYFeedModel.planner = nil
        var autoplay = DYTaste()
        for i in 0..<40 { autoplay.watch(pic("auto\(i)", ["二次元"], ["动漫"]), played: 20, finished: true, auto: true, pages: 6, now: t0) }
        check(autoplay.looks == nil && (autoplay.loved ?? []).isEmpty, "自动翻图不污染手动浏览记录或喜欢列表")
    }
    var uid = "A"
    let p = DYLocalFeed(directory: tmp, account: { uid })
    for i in 0..<6 { p.watched(make("k\(i)", cat, 20), played: 40, finished: true, now: t0); p.watched(make("f\(i)", film, 20), played: 1, finished: false, now: t0) }
    func ids(_ l: [DYAweme]) -> [String] { l.map(\.id) }
    let cats = (0..<8).map { make("c\($0)", cat, 30) }, films = (0..<8).map { make("m\($0)", film, 30) }
    let mid = (0..<8).map { make("o\($0)", ["类\($0)", "小类\($0)", "细\($0)"], 30) }
    let out = p.arrange(films + mid + cats, after: [], count: 8, now: t0, level: .normal, seen: { _ in false }, allow: all)
    let first = Array(out.prefix(8))
    check(first.filter { $0.id.hasPrefix("c") }.count == 2 && !first.contains { $0.id.hasPrefix("m") }, "喜欢的先放但 10 条最多 2 条，不喜欢的不放")
    check(!zip(first, first.dropFirst()).contains { $0.id.hasPrefix("c") && $1.id.hasPrefix("c") }, "同一类不连着")
    check(out.filter { $0.id.hasPrefix("m") }.count == 3 && out.suffix(3).allSatisfy { $0.id.hasPrefix("m") }, "不喜欢的只留 3 条垫底，隔很久再试一次")
    let again = p.arrange(films + mid, after: (0..<24).map { make("e\($0)") }, count: 1, now: t0, level: .normal, seen: { _ in false }, allow: all)
    check(again[0].id.hasPrefix("m"), "每 25 条试一次以前老划走的")
    check(p.arrange(films, after: [], count: 3, now: t0, level: .normal, seen: { _ in false }, allow: all).count == 8, "实在没别的，也不会没得看")
    let wide = p.arrange((0..<6).map { make("w\($0)", ["萌宠", "别的\($0)"], 30) } + mid, after: [], count: 8, now: t0, level: .normal, seen: { _ in false }, allow: all)
    let sameTop = wide.prefix(8).filter { $0.id.hasPrefix("w") }.count
    print("  前 8 条里同大类不同小类：\(sameTop)")
    check((1...3).contains(sameTop), "多次看过的大类仍会推荐，在其他内容充足时不超过三条")
    let same = p.arrange([make("s1", ["甲", "乙"], by: "x"), make("s2", ["丙", "丁"], by: "x"), make("s3", ["戊", "己"], by: "y", digg: 10)], after: [], count: 3, now: t0, level: .off, seen: { _ in false }, allow: all)
    check(same[1].id == "s3", "同一个作者不挨着")
    let lens = p.arrange([make("l1", ["甲", "乙"], 600, digg: 900000), make("s1", ["丙", "丁"], 30)], after: [], count: 2, now: t0, level: .normal, seen: { _ in false }, allow: all)
    check(ids(lens) == ["s1", "l1"], "短视频优先")
    check(ids(p.arrange([make("q1"), make("q2"), make("q3")], after: [make("q1")], count: 3, now: t0, level: .normal, seen: { $0 == "q2" }, allow: all)) == ["q3"], "列表里已有的、看过的不放")
    p.save()
    check(FileManager.default.fileExists(atPath: tmp.appendingPathComponent("A.json").path), "存到本机")
    uid = "B"; p.load()
    check(p.taste.watched == 0, "换账号各记各的")
    uid = "A"; p.load()
    check(p.taste.watched == 12, "换回来还在")
    p.clear()
    check(p.taste == DYTaste(), "清空")

    // —— 打底、喜欢的作者 ——
    let b = DouyinBridge()
    b.likes = (0..<6).map { make("L\($0)", cat, 20, by: "fan") }
    b.posts["sfan"] = (0..<6).map { make("P\($0)", cat, $0 == 0 ? 500 : 20, by: "fan") }
    uid = "C"
    await p.refill(b, now: t0, seen: { $0 == "P1" })
    check(p.taste.seeded == 6 && p.taste.watched == 0 && p.taste.score(make("x", cat), now: t0) > 0.2, "用喜欢和收藏打底")
    check(b.askedPosts == ["sfan"], "看看喜欢的作者还发了什么")
    let cr = p.arrange([], after: [], count: 4, now: t0, level: .normal, seen: { _ in false }, allow: all)
    check(ids(cr).sorted() == ["P2", "P3", "P4"], "只拿短的、没看过的，最多 3 条")
    let calls = b.likeCalls
    await p.refill(b, now: at(5), seen: { _ in false })
    check(b.likeCalls == calls && b.askedPosts.count == 1, "打底只做一次，同一个作者不反复问")

    // —— 统计 ——
    func row(_ t: Int, _ s: Double, _ r: Double?, p: Double = 10, f: Bool = false, a: [String] = []) -> DYFeedRow { DYFeedRow(t: t, e: "web", o: "web", k: nil, d: 20, p: p, f: f, r: r, s: s, a: a) }
    let sum = DYFeedSummary([row(1, 0, 1, p: 20, f: true, a: ["like", "collect"]), row(2, 0, -1, p: 1), row(3, 0, -1, p: 1, f: true), row(4, 0, nil, p: 2, a: ["dislike"])])
    check(sum.count == 4 && sum.finished == 0.5 && sum.skipped == 0.5 && sum.seconds == 6 && sum.loved == 0.25 && sum.disliked == 0.25, "汇总算得对")
    check(DYFeedSummary([]).count == 0 && DYFeedSummary.hitRate([row(1, 0, 1)]) == nil, "没记录、太少时不乱算")
    let good = (0..<20).map { row($0, 1, 1) }, bad = (20..<40).map { row($0, -1, -1) }
    check(DYFeedSummary.hitRate(good + bad) == 1 && DYFeedSummary.hitRate(good.map { var x = $0; x.s = 0; return x } + bad.map { var x = $0; x.s = 0; return x }) == 0.5, "全猜对 = 100%，打分都一样 = 50%")
    uid = "S"
    UserDefaults.standard.set("web", forKey: DYFeedSource.key)
    let st = DYLocalFeed(directory: tmp, account: { uid }), v1 = make("one", cat, 20, by: "au")
    st.act(v1, .like, now: t0); st.followed("au")
    st.watched(v1, played: 5, finished: false, feed: true, now: Date())
    st.act(v1, .collect); st.act(v1, .collect)
    st.watched(v1, played: 20, finished: true, feed: true, now: Date())
    st.watched(make("other", cat, 20), played: 20, finished: true, now: Date())
    st.dislike(make("bad", film, 20, by: "au"), played: 4, now: Date())
    st.watched(make("ad", cat, 20, ad: true), played: 20, finished: true, feed: true, now: Date())
    var sr = await st.statRows()
    check(sr[0].n == 2 && sr[1].n == 1, "划回来重看记了次数")
    check(sr.count == 2 && sr[0].a.sorted() == ["collect", "follow", "like"] && sr[0].p == 25 && sr[0].f, "划回来再看、先点赞后划走，都并进同一行；别的页面和广告不记")
    check(sr[0].s == 0 && sr[1].a == ["dislike"] && sr[1].p == 4, "猜的分数取点赞之前的；不感兴趣也记下来")
    check(sr[0].u == sr[1].u && !sr[0].u.isEmpty && sr[0].u != "au", "作者只留代号")
    let statFile = tmp.appendingPathComponent("S.rows.jsonl")
    let h = try! FileHandle(forWritingTo: statFile); try! h.seekToEnd(); try! h.write(contentsOf: Data("{\"t\":5,\n".utf8)); try! h.close()
    st.watched(make("two", cat, 20), played: 9, finished: false, feed: true, now: Date())
    sr = await st.statRows()
    check(sr.count == 3, "写坏一行不影响别的")
    let legacy = #"{"t":1,"e":"local","o":"web","c":["萌宠"],"h":[],"u":"","d":20,"p":3,"f":false,"s":0.1,"a":[],"m":3,"x":false,"v":1}"#
    check((try? JSONDecoder().decode(DYFeedRow.self, from: Data(legacy.utf8)))?.v == 1, "171 记的还能读")
    let out2 = await st.exportStats()
    let text = String(decoding: try! Data(contentsOf: out2!), as: UTF8.self)
    check(text.contains("\"rows\"") && text.contains("宠物猫") && !text.contains("\"au\"") && !text.contains("\"one\""), "导出的文件里没有作品编号和作者")
    let big = DYFeedStatsStore(), bigFile = tmp.appendingPathComponent("big.jsonl")
    var fat = row(0, 0.5, 0.5); fat.h = (0..<6).map { "很长很长的话题名字\($0)" }; fat.c = cat
    for i in 0..<15000 { fat.t = i; big.append(fat, to: bigFile) }
    let kept = await big.rows(bigFile), size = (try! FileManager.default.attributesOfItem(atPath: bigFile.path)[.size] as! NSNumber).intValue
    check(kept.count == DYFeedStatsStore.keep && kept.last!.t == 14999 && size < DYFeedStatsStore.maxBytes + 2000, "只留最近 3000 条，文件不会一直变大（\(size / 1000) KB）")
    st.clearStats()
    sr = await st.statRows()
    check(sr.isEmpty && st.taste.watched > 0, "清空统计不影响喜好")
    UserDefaults.standard.set("local", forKey: DYFeedSource.key)
    st.watched(make("left", cat, 20), played: 9, finished: false, feed: true, now: Date())
    sr = await st.statRows()
    check(sr.isEmpty, "上次留下来的几条不知道谁挑的，不记")

    // —— 不感兴趣：说清楚是哪方面 ——
    let pet = make("d1", cat, 90, by: "bob", topics: ["猫咪", "宠物猫", "搞笑"])
    let types = DYDislikeReason.types(pet), others = DYDislikeReason.others(pet)
    check(types.map(\.title) == ["所有萌宠", "宠物猫", "猫vlog"] && DYDislikeReason.topics(pet).map(\.title) == ["#猫咪", "#搞笑"], "列出各级类型和话题，重复的不列两遍")
    check(others.contains { $0.kind == .long } && !DYDislikeReason.others(make("s", cat, 20)).contains { $0.kind == .long }, "一分钟以上的才能选「太长」")
    let once = others.first { $0.kind == .once }!, author = others.first { $0.kind == .author }!, often = others.first { $0.kind == .often }!
    check(DYDislikeReason.toggle(once, in: types) == [once] && DYDislikeReason.toggle(types[0], in: [once]) == [types[0]] && DYDislikeReason.toggle(types[0], in: types) == Array(types.dropFirst()), "「只是这一条」不和别的一起选，再点一下取消")
    var fan = DYTaste(); for i in 0..<20 { fan.act(make("l\(i)", i % 2 == 0 ? cat : ["萌宠", "宠物狗", "狗狗"], 30, by: "p\(i)"), .like, now: t0) }
    let dog = make("dog", ["萌宠", "宠物狗", "狗狗"]), cat2 = make("cat", cat), bob = make("bob", ["美食", "做饭"], by: "bob")
    func after(_ reasons: [DYDislikeReason]) -> DYTaste { var x = fan; x.reject(pet, reasons, now: t0); return x }
    let onlyCat = after([types[1]]), wholePet = after([types[0]]), who = after([author]), tooMany = after([often]), just = after([once])
    check(onlyCat.wanted(cat2, now: t0) == -3 && onlyCat.wanted(dog, now: t0) == 0 && onlyCat.score(dog, now: t0) > 0.9 * fan.score(dog, now: t0), "只说不喜欢猫：猫不推了，狗不受影响")
    check(!onlyCat.loved!.contains { $0.type == "2:宠物猫" } && onlyCat.loved!.contains { $0.type == "2:宠物狗" }, "也不再拿以前喜欢的猫去找相关的")
    check(wholePet.wanted(dog, now: t0) == -3 && wholePet.wanted(cat2, now: t0) == -3, "说不喜欢整个大类：猫狗都不推")
    check(who.score(bob, now: t0) <= -0.5 && who.wanted(cat2, now: t0) == 0 && who.score(cat2, now: t0) == fan.score(cat2, now: t0), "只说不想看这个作者：类型不受影响")
    check(tooMany.wanted(cat2, now: t0) == -2 && tooMany.score(cat2, now: t0) == fan.score(cat2, now: t0), "只说推得太多：少推，不当成不喜欢")
    check(just == fan && after([]).score(cat2, now: t0) < fan.score(cat2, now: t0), "只是这一条：什么都不改；没选原因：和以前一样整条都扣")
    var tl = DYTaste(); tl.reject(make("long", film, 100), [DYDislikeReason(kind: .long, key: "l:3", title: "")], now: t0)
    check(tl.score(make("x", cat, 100), now: t0) < -0.1 && tl.score(make("x", film, 20), now: t0) == 0, "嫌太长：差不多长的都往后排，类型不扣")
    var w1 = DYTaste()
    for _ in 0..<4 { w1.want("2:宠物猫", -2, now: t0) }
    check(w1.wanted(cat2, now: t0) == -2.4, "一直说太多，也只是很少推，不会完全不推")
    w1.want("2:宠物猫", 0, now: t0); check(w1.wanted(cat2, now: t0) == -2.4, "说刚刚好：保持现在这样")
    check(abs(w1.wanted(cat2, now: at(60 * 1440)) + 1.2) < 0.01, "两个月淡一半")
    var fg = onlyCat; fg.forgive("2:宠物猫", now: t0)
    check(fg.wanted(cat2, now: t0) == 0 && fg.liking(of: "2:宠物猫", now: t0) >= 0, "能反悔")
    let oldTaste = try! JSONSerialization.jsonObject(with: JSONEncoder().encode(DYTaste())) as! [String: Any]
    check(oldTaste["wants"] == nil && (try? JSONDecoder().decode(DYTaste.self, from: JSONSerialization.data(withJSONObject: oldTaste))) != nil, "172 存的喜好还能读")

    // —— 说过想多看 / 少看，真的照着推 ——
    func served(_ wants: [Int]) async -> [DYAweme] {
        uid = "W\(wants)"
        DYShortMix.shared.reset()
        let q = DYLocalFeed(directory: tmp, account: { uid })
        for i in 0..<6 { q.watched(make("k\(i)", cat, 20), played: 40, finished: true, now: t0) }
        for w in wants { q.answered(make("k0", cat, 20), feel: nil, more: w, now: t0) }
        var list: [DYAweme] = [], pool: [DYAweme] = []
        for i in 0..<60 {
            pool = q.arrange(pool + [make("c\(i)", cat, 30)] + (0..<3).map { make("o\(i)-\($0)", ["类\((i + $0) % 7)", "小类\((i * 3 + $0) % 21)"], 30) }, after: list, count: 1, now: t0, level: .normal, seen: { _ in false }, allow: all)
            list.append(pool.removeFirst())
        }
        return list
    }
    func most(_ l: [DYAweme], _ n: Int) -> Int { (0...(l.count - n)).map { i in l[i..<(i + n)].filter { $0.id.hasPrefix("c") }.count }.max()! }
    let plain = await served([]), much = await served([2]), few = await served([-1]), rarely = await served([-2])
    let counts = [rarely, few, plain, much].map { l in l.filter { $0.id.hasPrefix("c") }.count }
    print("  60 条里喜欢的那类出现几次：太多了 \(counts[0])，有点多 \(counts[1])，没说过 \(counts[2])，多来很多 \(counts[3])")
    check(most(plain, 10) == 2 && most(much, 10) == 3 && most(few, 10) == 1 && most(rarely, 20) == 1, "10 条里最多：平时 2 条，想多看 3 条，嫌多 1 条；太多了 20 条里 1 条")
    check(counts[0] < counts[1] && counts[1] < counts[2] && counts[2] < counts[3] && counts[0] > 0, "几档一档比一档多，嫌多的也没完全消失")
    uid = "X"
    let rj = DYLocalFeed(directory: tmp, account: { uid })
    for i in 0..<10 { rj.watched(make("k\(i)", cat, 20), played: 40, finished: true, now: t0) }
    rj.dislike(make("k0", cat, 20), [types[1]], now: t0)
    let gone = rj.arrange((0..<6).map { make("c\($0)", cat, 30) } + (0..<30).map { make("o\($0)", ["类\($0 % 9)", "小类\($0)"], 30) }, after: (0..<24).map { make("e\($0)") }, count: 8, now: t0, level: .normal, seen: { _ in false }, allow: all)
    check(!gone.prefix(8).contains { $0.id.hasPrefix("c") } && rj.unwanted(make("c", cat)), "以前再喜欢，说了不看就不放，隔很久再试也轮不到")

    // —— 提问页 ——
    let ud = UserDefaults(suiteName: "feed-ask-test")!; ud.removePersistentDomain(forName: "feed-ask-test")
    uid = "Q"
    UserDefaults.standard.set("web", forKey: DYFeedSource.key)
    let qf = DYLocalFeed(directory: tmp, account: { uid }), ask = DYFeedAsk(defaults: ud), now = Date()
    let qv = make("qv", cat, 20, by: "au"), other = make("qo", film, 20)
    var waited = 0; while !ask.ready(qv, rate: .rare) { ask.passed(rate: .rare); waited += 1 }
    check(waited == 15 && !ask.ready(qv, rate: .off) && !ask.ready(make("nc"), rate: .rare) && !ask.ready(make("ad", cat, ad: true), rate: .rare), "刚装上也先刷一阵再问；关掉就不问；没分类的、广告不问")
    qf.watched(qv, played: 20, finished: true, feed: true, now: now)
    let page = ask.page(for: qv)
    check(page.isAsk && !qv.isAsk && ask.ready(qv, rate: .rare), "还没划到的不算问过")
    ask.shown(page.id, feed: qf, rate: .rare, now: now)
    check((25...50).contains(ask.left) && !ask.ready(qv, rate: .rare), "问过以后隔 25～50 条")
    ask.feel(page.id, .bad); ask.feel(page.id, .good); ask.more(page.id, -1)
    check(qf.taste.wanted(qv) == 0, "离开前可以改，不马上算")
    ask.leave(page.id, feed: qf, rate: .rare, now: now); ask.more(page.id, 2); ask.leave(page.id, feed: qf, rate: .rare, now: now)
    check(abs(qf.taste.wanted(qv) + 1) < 0.01 && ask.closed.contains(page.id), "离开时算一次，之后不能再改")
    qf.watched(other, played: 1, finished: false, feed: true, now: now)
    while ask.left > 0 { ask.passed(rate: .rare) }
    check(!ask.ready(qv, rate: .rare, now: now) && ask.ready(qv, rate: .rare, now: now.addingTimeInterval(4 * 86400)) && ask.ready(other, rate: .rare, now: now), "同一类三天内不重复问，别的类可以")
    let p2 = ask.page(for: other)
    ask.shown(p2.id, feed: qf, rate: .rare, now: now); ask.leave(p2.id, feed: qf, rate: .rare, now: now)
    check(ask.skips == 1 && ask.left >= 50, "没答：下次隔得更久")
    ask.passed(rate: .more); check(ask.left < 75, "设置改勤了，不用等很久才生效")
    qf.dislike(make("qd", cat, 20, topics: ["搞笑"]), [types[1], DYDislikeReason(kind: .topic, key: "#搞笑", title: ""), author], played: 3, now: now)
    qf.dislike(make("qe", film, 20), played: 3, now: now)
    let qr = await qf.statRows()
    check(qr.count == 4 && qr[0].a == ["asked", "good"] && qr[0].j == -1 && qr[1].a == ["asked"] && qr[1].j == nil, "问没问、答了什么都记在那条视频上")
    check(qr[2].b == ["2:宠物猫", "#搞笑", "author"] && qr[3].b == [], "不感兴趣的原因记下来，作者不记是谁")
    let qa = DYFeedSummary.asked(qr)
    check(qa.asked == 2 && qa.answered == 1 && qa.good == 1 && qa.less == 1 && qa.more == 0, "统计页：问了几次、答了什么")
    check(DYFeedSummary.reasons(qr).map(\.name).sorted() == ["#搞笑", "不想看这个作者", "宠物猫", "没说原因"].sorted(), "统计页：不感兴趣的原因")
    check(DYFeedSummary.hitRate((0..<20).map { row($0, 1, -1, a: ["asked", "good"]) } + (20..<40).map { row($0, -1, 1, a: ["asked", "bad"]) }) == 1, "猜得准不准：亲口说的比看多久算数")
    let qx = await qf.exportStats(), qj = try! JSONSerialization.jsonObject(with: Data(contentsOf: qx!)) as! [String: Any]
    check((qj["wants"] as! [String: Double])["2:宠物猫"] == -3 && (qj["settings"] as! [String: String])["ask"] == "rare", "导出文件里有想多看 / 少看的类型")
    UserDefaults.standard.set("local", forKey: DYFeedSource.key)

    // 列表里夹着提问页，重排时不会混进候选
    let lm = DYFeedModel(defaults: UserDefaults(suiteName: "local-feed-ask")!)
    DYFeedModel.planner = DYLocalFeed(directory: tmp, account: { "ask" })
    lm.items = (0..<8).map { make("i\($0)", ["类\($0)", "小\($0)"], 30) }
    lm.items.insert(ask.page(for: lm.items[4]), at: 5)
    lm.replan(after: 0)
    check(!lm.items.contains(where: \.isAsk) && !lm.pool.contains(where: \.isAsk) && lm.items.count >= 7, "重新挑后面的：提问页拿掉，不进候选")
    lm.items.insert(ask.page(for: lm.items[1]), at: 2)
    let nextID = lm.items[3].id
    check(lm.dropAsk(after: 1) && lm.items[2].id == nextID && !lm.dropAsk(after: 1), "自动连播：拿掉提问页，后面的顶上来")
    let n0 = lm.items.count
    lm.drop(after: 0) { $0.id == nextID }
    check(lm.items.count == n0 - 1 && !lm.items.contains { $0.id == nextID }, "刚说不看的，已经排好的也拿掉")
    lm.drop(after: 0) { _ in true }
    check(lm.items.count == n0 - 1, "全都不想看时先留着，不会划不动")

    // —— 图文：认出是哪种 ——
    func kind(_ a: DYAweme) -> [String?] { let l = DYPicture.labels(a); return [l.main, l.subject, l.form, l.top] }
    check(kind(pic("p1", ["二次元", "二次元内容"], ["芙莉莲", "插画"])) == ["动漫图", "动漫图", "绘画手作", "二次元"], "动漫插画 → 动漫图")
    check(kind(pic("p2", ["二次元", "二次元内容"], ["原神", "梗图"])) == ["梗图", "动漫图", "梗图", "二次元"] || kind(pic("p2", ["二次元", "二次元内容"], ["原神", "梗图"]))[0] == "梗图", "动漫梗图 → 梗图，也记得是动漫的")
    check(kind(pic("p3", [], ["猫咪", "搞笑"])) == ["萌宠图", "萌宠图", "梗图", "萌宠"], "没有分类也能从话题认；只带「搞笑」的猫图还是萌宠图")
    check(kind(pic("p4", [], [], title: "今日份沙雕图分享"))[0] == "梗图" && kind(pic("p5", [], ["头像", "动漫头像"]))[0] == "壁纸头像" && kind(pic("p6", ["二次元", "cos"], ["cos"]))[0] == "cos图" && kind(pic("p7", [], ["漫画推荐"]))[0] == "漫画", "梗图、头像、cos、漫画各归各的")
    check(kind(pic("p8", ["美食", "美食教程"], ["教程", "家常菜"]))[0] == "美食图" && kind(pic("p9", ["三农", "农村生活"]))[0] == "三农图" && kind(pic("p10"))[0] == "其他图文", "美食教程算美食；表里没有的用抖音的分类；什么线索都没有算其他")
    check(kind(pic("p11", [], ["costco"]))[2] == nil && kind(pic("p12", [], ["天猫"]))[1] == nil, "costco 不是 cos，天猫不是猫")
    check(DYTaste.typeKey(make("v", cat)) == "2:宠物猫" && DYTaste.categoryKeys(make("v", cat)) == ["1:萌宠", "2:宠物猫", "3:猫vlog"], "视频的分类不变")

    // —— 图文：看得怎样、喜好分开记 ——
    let anime = ["二次元", "二次元内容"], look = ["时尚", "穿搭"]
    check(DYPicture.part(seconds: 1, seen: 1, total: 9) < 0.1 && abs(DYPicture.part(seconds: 11, seen: 6, total: 6) - 1) < 0.01 && DYPicture.part(seconds: 3.5, seen: 1, total: 1) == 1, "停多久、翻几张各算一半")
    var g = DYTaste()
    check(g.watch(pic("a", anime, ["动漫"]), played: 15, finished: true, pages: 6, now: t0)! > 0.6 && g.watch(pic("b", look, ["穿搭"]), played: 0.5, finished: false, pages: 1, now: t0)! < -0.8, "翻完的算喜欢，刚出来就划走的不喜欢")
    check(g.watch(pic("z", anime), played: 0, finished: false, now: t0) == nil, "没停留的不算")
    for i in 0..<8 { g.watch(pic("a\(i)", anime, ["动漫"]), played: 14, finished: true, pages: 6, now: t0); g.watch(pic("b\(i)", look, ["穿搭"]), played: 1, finished: false, pages: 1, now: t0) }
    let sa = g.score(pic("x", anime, ["新番"]), now: t0), sb = g.score(pic("y", look, ["ootd"]), now: t0), sc = g.score(pic("w", ["美食", "做饭"], ["美食"]), now: t0)
    print("  只爱看动漫图的人：动漫图 \(String(format: "%.2f", sa))，没看过的美食图 \(String(format: "%.2f", sc))，穿搭图 \(String(format: "%.2f", sb))")
    check(sa > 0.4 && sb < -0.3 && abs(sc) < 0.15, "图文不当成一类：喜欢动漫图、不喜欢穿搭图，互不牵连")
    let va = g.score(make("v", anime + ["同人"]), now: t0)
    check(va > 0.05 && va < sa * 0.7, "爱看动漫图，动漫视频也加一点分，但少得多")
    var vid = DYTaste(); for i in 0..<10 { vid.act(make("v\(i)", anime, 30), .like, now: t0) }
    check(vid.score(pic("x", anime, ["动漫"]), now: t0) > 0.15 && vid.score(pic("y", look, ["穿搭"]), now: t0) == 0, "还没看过图文时，先照看视频的喜好猜")
    var none = DYTaste(); for i in 0..<30 { none.watch(pic("n\(i)", [anime, look, cat][i % 3], []), played: 0.8, finished: false, pages: 1, now: t0) }
    var fond = DYTaste(); for i in 0..<30 { fond.watch(pic("n\(i)", [anime, look, cat][i % 3], []), played: 12, finished: true, pages: 6, now: t0) }
    var idle = DYTaste(); for i in 0..<30 { idle.watch(pic("n\(i)", [anime, look, cat][i % 3], []), played: 21, finished: true, auto: true, pages: 6, now: t0) }
    func rate(_ t: DYTaste) -> Int { DYPictureMix.auto.every(liking: t.liking(of: DYPicture.all, now: t0)) }
    print("  自动：图文条条划走 → 每 \(rate(none)) 条放 1 条，条条看完 → \(rate(fond))，一直自动连播 → \(rate(idle))，刚开始 → \(rate(DYTaste()))")
    check(rate(none) == 20 && rate(fond) == 3 && rate(DYTaste()) == 5 && rate(idle) >= 4, "放多少看你爱不爱看；自动连播翻完的不当成爱看")
    let rs = DYDislikeReason.types(pic("p", anime, ["动漫", "梗图"]))
    check(rs.map(\.title) == ["梗图", "动漫图", "所有图文", "二次元（视频也算）"], "不感兴趣能选：这种形式、这种内容、所有图文、连视频一起")
    var no = g; no.reject(pic("p", anime, ["动漫", "梗图"]), [rs[0]], now: t0)
    check(no.wanted(pic("q", look, ["梗图"]), now: t0) == -3 && no.wanted(pic("q", anime, ["动漫"]), now: t0) == 0 && no.score(pic("q", anime, ["动漫"]), now: t0) > 0.35, "只说不看梗图：动漫图不受影响")
    var noAll = g; noAll.reject(pic("p", anime, ["动漫"]), [rs[2]], now: t0)
    check(noAll.wanted(pic("q", look), now: t0) == -3 && noAll.wanted(make("v", anime), now: t0) == 0 && !(noAll.loved ?? []).contains { $0.type.hasPrefix("p:") }, "说不看所有图文：图文都不放，视频照旧")
    var once2 = g; once2.act(pic("p", look, ["穿搭"]), .dislike, now: t0)
    check(once2.liking(of: DYPicture.all, now: t0) > g.liking(of: DYPicture.all, now: t0) - 0.25, "一条图文不感兴趣，不至于图文都不推了")
    var before173 = DYTaste(); before173.seed([make("l", cat)], now: t0)
    var raw173 = try! JSONSerialization.jsonObject(with: JSONEncoder().encode(before173)) as! [String: Any]; raw173["pictured"] = nil; raw173["looks"] = nil
    var up = try! JSONDecoder().decode(DYTaste.self, from: JSONSerialization.data(withJSONObject: raw173))
    check(up.pictured == nil && up.seeded == 1, "173 存的喜好还能读，知道要补学图文")
    up.seedPictures([make("l", cat), pic("lp", anime, ["动漫"])], now: t0)
    check(up.liking(of: "p:动漫图", now: t0) > 0.05 && up.liking(of: "2:宠物猫", now: t0) == before173.liking(of: "2:宠物猫", now: t0) && up.pictured == true, "只补图文，视频不重复算")

    // —— 图文：怎么放 ——
    let ks: [(String, [String], [String])] = [("动漫", anime, ["动漫"]), ("穿搭", look, ["穿搭"]), ("梗", ["休闲", "搞笑"], ["梗图"]), ("美食", ["美食", "做饭"], ["食谱"]), ("风景", ["旅游", "旅行摄影"], ["风景"]), ("壁纸", ["随拍", "摄影"], ["壁纸"])]
    func feedAlbums(_ who: String, _ mix: DYPictureMix, _ feel: @escaping (String) -> Double, _ n: Int = 120) async -> (list: [DYAweme], feed: DYLocalFeed) {
        uid = "PIC" + who
        DYShortMix.shared.reset()
        var dice = RNG(s: 5), now = t0, list: [DYAweme] = [], pool: [DYAweme] = []
        let q = DYLocalFeed(directory: tmp, account: { uid })
        for i in 0..<n {
            pool += (0..<2).map { make("o\(i)-\($0)", ["类\((i + $0 * 5) % 11)", "小类\((i * 3 + $0) % 31)"], 30) }
            // 每种图文来的机会一样多
            if i % 2 == 0 { let k = ks[Int.random(in: 0..<ks.count, using: &dice)]; pool.append(pic("g\(i)", k.1, k.2)) }
            pool = q.arrange(pool, after: list, count: 1, now: now, level: .normal, mix: mix, seen: { _ in false }, allow: all)
            let a = pool.removeFirst(); list.append(a); q.placed([a], how: .pick, wideOnly: false)
            now += 20
            if a.isPicture {
                let f = feel(ks.first { $0.1 == a.categories! }!.0), full = f > 0 ? true : f < 0 ? false : Bool.random(using: &dice)
                q.watched(a, played: full ? 13 : 1, finished: full, pages: full ? 6 : 1, feed: true, now: now)
            } else { q.watched(a, played: 12, finished: false, feed: true, now: now) }
        }
        return (list, q)
    }
    func names(_ l: [DYAweme]) -> [String: Int] { Dictionary(grouping: l.filter(\.isPicture)) { a in ks.first { $0.1 == a.categories! }!.0 }.mapValues(\.count) }
    let otaku = await feedAlbums("otaku", .auto) { ["动漫", "梗"].contains($0) ? 1 : ["穿搭", "风景"].contains($0) ? -1 : 0 }
    let n1 = names(otaku.list), later1 = names(Array(otaku.list[60...]))
    print("  爱看动漫图和梗图的人 120 条里的图文：\(n1.sorted { $0.value > $1.value }.map { "\($0.key) \($0.value)" }.joined(separator: "、"))")
    check((later1["动漫"] ?? 0) + (later1["梗"] ?? 0) >= 2 * ((later1["穿搭"] ?? 0) + (later1["风景"] ?? 0) + 1), "很快就多放动漫图和梗图，少放穿搭图和风景图")
    check(n1.keys.count >= 4, "别的种类也还会试")
    let albums1 = otaku.list.enumerated().filter { $0.element.isPicture }.map(\.offset)
    check(albums1[0] >= 2 && zip(albums1, albums1.dropFirst()).allSatisfy { $1 - $0 >= 3 }, "头两条不放图文，图文之间至少隔 2 条")
    let types1 = otaku.list.filter(\.isPicture).map { DYTaste.typeKey($0)! }
    check((0...(types1.count - 6)).allSatisfy { i in Dictionary(grouping: types1[i..<(i + 6)]) { $0 }.values.map(\.count).max()! <= 4 }, "再喜欢，6 条图文里也不会全是同一种")
    let fan2 = await feedAlbums("fan", .auto) { _ in 1 }, hater = await feedAlbums("hater", .auto) { _ in -1 }
    let few2 = await feedAlbums("few", .few) { _ in 1 }, many2 = await feedAlbums("many", .many) { _ in -1 }, off2 = await feedAlbums("off", .off) { _ in 1 }
    let placed3 = [fan2, hater, few2, many2].map { $0.list.filter(\.isPicture).count }
    print("  120 条里放了几条图文：爱看 \(placed3[0])、不爱看 \(placed3[1])（自动），选「少」\(placed3[2])，选「多」\(placed3[3])")
    check(placed3[0] >= 30 && placed3[1] <= 14 && (11...12).contains(placed3[2]), "自动：爱看的多放，不爱看的少放；「少」每 10 条 1 条")
    check((3...14).contains(placed3[3]) && placed3[1] >= 3, "条条划走：不喜欢的种类会拿掉，隔很久再试一条，不会永远没有")
    let gapsH = hater.list.enumerated().filter { $0.element.isPicture }.map(\.offset)
    check(zip(gapsH, gapsH.dropFirst()).suffix(1).allSatisfy { $1 - $0 >= 19 }, "越往后隔得越久")
    uid = "PIChater"
    let early = hater.feed.arrange((0..<9).map { make("o\($0)", ["类\($0)", "小\($0)"], 30) } + [pic("bad", ks[1].1, ks[1].2)], after: [], count: 8, now: t0.addingTimeInterval(2400), level: .normal, mix: .auto, seen: { _ in false }, allow: all)
    check(!early.prefix(8).contains(where: \.isPicture), "刚打开不会拿不爱看的图文来试")
    let vids = otaku.list.filter { !$0.isPicture }
    check(vids.count >= 80 && Set(vids.suffix(40).map { DYTaste.typeKey($0)! }).count >= 15, "视频照常放，种类没变少")
    uid = "PICotaku"
    let pr = await otaku.feed.statRows()
    let albumRow = pr.first { $0.i != nil }!
    check(pr.filter { $0.i != nil }.count == n1.values.reduce(0, +) && albumRow.i![1] == 6 && albumRow.d == 0 && albumRow.c.count >= 2, "统计里记下是哪种图文、翻了几张")
    check(DYFeedSummary.pictures(pr).first.map { ["动漫图", "梗图"].contains($0.name) && $0.rows.count >= 5 } == true, "统计页按种类列图文")
    let px = await otaku.feed.exportStats(), pj = try! JSONSerialization.jsonObject(with: Data(contentsOf: px!)) as! [String: Any]
    check((pj["taste"] as! [String: Any])["p:动漫图"] != nil && (pj["settings"] as! [String: String])["pictures"] != nil && (pj["tuning"] as! Int) == 6, "导出里有各种图文的喜好")
    _ = off2

    // —— 图文：不够时去搜 ——
    let sk = "douyin_picture_search_v1"; UserDefaults.standard.removeObject(forKey: sk)
    UserDefaults.standard.set("local", forKey: DYFeedSource.key)
    DYShortMix.shared.reset()
    uid = "SEARCH"
    let sf = DYLocalFeed(directory: tmp, account: { uid }), sbr = DouyinBridge()
    for i in 0..<6 { sf.watched(pic("w\(i)", anime, ["芙莉莲"]), played: 14, finished: true, pages: 6, now: t0) }
    sbr.found = { w, off in [pic("s\(w)\(off)1", anime, ["动漫"]), pic("s\(w)\(off)2", anime, ["动漫"], digg: 20), make("s\(w)\(off)3", anime), pic("seen", anime)] }
    await sf.refill(sbr, now: t0, seen: { $0 == "seen" })
    check(sbr.searched == ["芙莉莲 图片@0"], "先搜最喜欢的种类里喜欢的话题")
    await sf.refill(sbr, now: t0.addingTimeInterval(200), seen: { _ in false })
    check(sbr.searched.count == 1, "5 分钟内不再搜")
    let sp = sf.arrange((0..<10).map { make("o\($0)", ["类\($0)", "小\($0)"], 30) }, after: [], count: 6, now: t0, level: .normal, mix: .auto, seen: { _ in false }, allow: all)
    check(sp.prefix(6).filter(\.isPicture).map(\.id) == ["s芙莉莲 图片01"], "视频、没几个赞的、看过的不要；排在第 3 条以后")
    var clockS = t0
    for _ in 0..<30 { clockS += 301; await sf.refill(sbr, now: clockS, seen: { _ in true }) }
    print("  接着搜：\(sbr.searched.dropFirst().prefix(8).joined(separator: "，"))")
    check(sbr.searched.count == 12, "一天最多 12 次")
    check(Set(sbr.searched.map { $0.split(separator: "@")[0] }).count >= 7, "换着词搜，也试没看过的种类")
    clockS += 86400; await sf.refill(sbr, now: clockS, seen: { _ in true })
    check(sbr.searched.count == 13, "第二天接着用")
    sbr.found = { _, _ in throw Blocked() }
    clockS += 400; await sf.refill(sbr, now: clockS, seen: { _ in true })
    sbr.found = { _, _ in [] }
    let sf2 = DYLocalFeed(directory: tmp, account: { uid })
    clockS += 6 * 3600; await sf2.refill(sbr, now: clockS, seen: { _ in true })
    check(sbr.searched.count == 14, "抖音要验证：停半天，重开 App 也记得")
    UserDefaults.standard.removeObject(forKey: sk)
    UserDefaults.standard.set("off", forKey: DYPictureMix.key)
    await sf2.refill(sbr, now: clockS.addingTimeInterval(9999), seen: { _ in true })
    let offModel = DYFeedModel(defaults: UserDefaults.standard)
    check(sbr.searched.count == 14 && offModel.withoutDisabledLive([pic("a"), make("b")]).map(\.id) == ["b"], "设成不放：不搜，推荐里也不出现")
    UserDefaults.standard.removeObject(forKey: DYPictureMix.key)
    check(offModel.withoutDisabledLive([pic("a"), make("b")]).count == 2, "默认放")
    var coldQ: [String] = []; uid = "COLD"
    let cold = DYLocalFeed(directory: tmp, account: { uid }), cbr = DouyinBridge(); cbr.found = { w, _ in coldQ.append(w); return [] }
    await cold.refill(cbr, now: clockS)
    check(coldQ == ["动漫图片"] || coldQ == ["梗图"], "什么都不知道时，先从大家都爱看的开始")
    UserDefaults.standard.removeObject(forKey: sk)

    // —— 相关视频、以前喜欢的 ——
    uid = "R"
    let rp = DYLocalFeed(directory: tmp, account: { uid }), rb = DouyinBridge()
    DYShortMix.shared.reset()
    rb.likes = [make("L1", film, 30), make("L2", ["美食", "美食测评", "零食"], 30)]
    rb.related = { seed in (0..<10).map { make("\(seed)r\($0)", seed == "L1" ? film : seed == "L2" ? ["美食", "美食测评", "零食"] : cat, 30) } }
    await rp.refill(rb, now: t0, seen: { _ in false })
    check(rp.taste.loved!.count == 2 && rp.taste.seeded == 2, "先记下以前喜欢的")
    for i in 0..<4 { DYShortMix.shared.interest(make("now\(i)", cat, 30), strong: false) }
    var shownItems: [DYAweme] = [], stock: [DYAweme] = [], when = 0.0
    for i in 0..<80 {
        when += 20
        await rp.refill(rb, now: t0.addingTimeInterval(when), seen: { _ in false })
        await DYShortMix.shared.refill(rb, now: t0.addingTimeInterval(when), level: .normal, seen: { _ in false })
        stock = rp.arrange(stock + (0..<3).map { make("base\(i)-\($0)", ["类\(($0 + i) % 9)", "小类\(($0 + i) % 9)"], 30) }, after: shownItems, count: 1, now: t0.addingTimeInterval(when), level: .normal, seen: { _ in false }, allow: all)
        let got = [stock.removeFirst()]
        rp.placed(got, how: .pick, wideOnly: false); shownItems += got
    }
    let bySeed = Dictionary(grouping: shownItems.filter { $0.id.contains("r") }) { $0.id.split(separator: "r").first! }
    check(bySeed.values.allSatisfy { $0.count <= 2 } && bySeed.count >= 3, "照着同一条找来的最多放 2 条（\(bySeed.mapValues(\.count))）")
    check(bySeed["L1"] != nil && bySeed["L2"] != nil, "以前喜欢的类型也会拿去找相关的，不会只跟着刚看的走")
    check(!(0..<70).contains { i in shownItems[i..<(i + 10)].filter { $0.id.contains("r") }.count > 2 }, "10 条里相关视频最多 2 条")

    // —— 相近的类型 ——
    let map = ["萌宠": ["亲子": 0.8, "游戏": -0.5]]
    let nb = DYInterestMap.nearby(["萌宠": 0.4], table: map)
    check(nb["亲子"]! > 0.5 && nb["游戏"]! < 0 && DYInterestMap.nearby([:], table: map).isEmpty, "喜欢这类的人还喜欢什么：能加也能减")
    check(DYInterestMap.nearby(["萌宠": 0.03], table: map)["亲子"]! < 0.1, "喜好还很淡时不乱猜")
    check(DYInterestMap.table.count >= 20 && DYInterestMap.table.allSatisfy { a, row in row.allSatisfy { abs($0.value) <= 1 && DYInterestMap.table[$0.key]?[a] == $0.value } }, "关联表读得出来，两边对称（\(DYInterestMap.table.count) 个大类）")
    uid = "N"
    DYShortMix.shared.reset()
    let np = DYLocalFeed(directory: tmp, account: { uid })
    for i in 0..<4 { np.watched(make("nk\(i)", cat, 20), played: 40, finished: true, now: t0) }
    let nine = (0..<9).map { make("e\($0)", ["类\($0)", "小类\($0)"]) }
    let tenth = np.arrange((0..<6).map { make("z\($0)", ["类九\($0)", "小类九\($0)"], 30, digg: 100000) } + [make("dog", ["萌宠", "宠物狗", "狗狗"], 30)], after: nine, count: 1, now: t0, level: .normal, seen: { _ in false }, allow: all)
    check(tenth[0].id == "dog", "爱看猫，探索时先试狗")

    // —— 接上真实的推荐列表，假用户刷 300 条。相关视频、关注的人都接上；同一大类推多了会腻 ——
    let oldLoves = ["宠物猫", "美食测评", "竞技体育"]
    struct Run { var feel: [Double] = [], items: [DYAweme] = [], pages = 0, parts: [Double] = [], asked = 0 }
    func run(_ local: Bool, seed: UInt64, person: Person, autoplay: Bool = false, flipAt: Int? = nil, asking: Bool = false, steps: Int = 300) async -> Run {
        let w = World(seed), bridge = DouyinBridge(), model = DYFeedModel(defaults: UserDefaults(suiteName: "local-feed-\(seed)")!)
        bridge.page = { (0..<10).map { _ in w.one() } }
        func short(_ c: [String], by u: String? = nil) -> DYAweme { let a = w.one((c, 1, 0), by: u); w.kind[a.id] = c; return a }
        bridge.likes = (0..<24).map { i in short(kinds.first { $0.c.last == oldLoves[i % 3] }?.c ?? ["萌宠", "宠物猫"]) }
        bridge.related = { id in w.hit() < 0.55 ? (0..<10).map { _ in short(w.kind[id] ?? ["随拍", "生活记录"]) } : [] }
        bridge.follow = (0..<30).map { i in short([["科技", "科技周边"], ["剧情演绎", "剧情"], ["游戏", "射击游戏"]][i % 3], by: "f\(i % 8)") }
        uid = "sim\(seed)\(local ? "L" : "W")\(asking ? "Q" : "")"   // 各学各的，都从零开始
        DYShortMix.shared.reset()
        let plan = DYLocalFeed(directory: tmp, account: { uid })
        UserDefaults.standard.set(local ? "local" : "web", forKey: DYFeedSource.key)
        var who = person, rng = RNG(s: seed &+ 99), now = t0, out = Run()
        let sim = SimPlanner(plan, now); DYFeedModel.planner = sim
        let suite = "feed-ask-\(seed)", box = UserDefaults(suiteName: suite)!; box.removePersistentDomain(forName: suite)
        let q = DYFeedAsk(defaults: box); var dice = RNG(s: seed &+ 7); q.random = { Int.random(in: $0, using: &dice) }
        if local { await plan.refill(bridge, now: now, seen: { _ in false }) }
        await model.loadMore(bridge)
        for i in 0..<steps {
            if i == flipAt { (who.loves, who.hates) = (who.hates, who.loves) }
            if model.items.count <= i { await model.loadMore(bridge) }
            let a = model.items[i], u = who.feel(a)
            w.kind[a.id] = a.categories
            out.feel.append(u)
            let bored = model.items[max(0, i - 8)..<i].filter { $0.categories?.first == a.categories?.first }.count >= 3
            let mean = (u > 0 ? 1.0 : u < 0 ? 0.08 : 0.35) * (a.duration > 180 ? 0.25 : 1) * (bored ? 0.4 : 1)
            let part = autoplay ? 1 : min(max(mean + Double.random(in: -0.3...0.3, using: &rng), 0.02), 2)
            out.parts.append(min(part, 1))
            if u > 0, Double.random(in: 0..<1, using: &rng) < 0.15 { plan.act(a, .like, now: now) }
            plan.watched(a, played: max(part * a.duration, 0.5), finished: part >= 1, auto: autoplay, feed: true, now: now)
            if part >= 0.95 && plan.canSuggestRelated(a, auto: autoplay, now: now) { DYShortMix.shared.interest(a, strong: false, auto: autoplay) }
            q.passed(rate: .rare)
            if asking, part * a.duration >= DYFeedAsk.settle, q.ready(a, rate: .rare, now: now) {
                let id = q.page(for: a).id
                q.shown(id, feed: plan, rate: .rare, now: now); q.feel(id, u > 0 ? .good : u < 0 ? .bad : .soso); q.more(id, u > 0 ? 1 : u < 0 ? -2 : 0); q.leave(id, feed: plan, rate: .rare, now: now)
                out.asked += 1
            }
            now += max(part * a.duration, 1); sim.now = now
            // 和 DYRecommendFeedHost.planAhead 同一个顺序
            if local {
                if plan.takeChange() { model.replan(after: i) }
                model.topUp(plan.ahead - (model.items.count - i - 1))
                await plan.refill(bridge, now: now, seen: { _ in false })
                await DYShortMix.shared.refill(bridge, now: now, level: .normal, seen: { _ in false })
                let left = model.items.count - i - 1
                if left < plan.ahead || plan.needsMore(model.pool.count) { await model.loadMore(bridge, want: max(0, plan.ahead - left)) }
            } else if model.items.count - i - 1 < 6 { await model.loadMore(bridge) }
        }
        check(Set(model.items.map(\.id)).count == model.items.count, (local ? "本地" : "网页") + "：没有重复的")
        let rows = await plan.statRows()
        check(rows.count >= steps - 5 && rows.allSatisfy { $0.e == (local ? "local" : "web") }, (local ? "本地" : "网页") + "：每条都记进统计，来源没记错（\(rows.count) 条）")
        if let h = DYFeedSummary.hitRate(rows) { hits.append((local, h)) }
        if local, seed == 1 { print("  探索：", Dictionary(grouping: rows.compactMap(\.k)) { $0 }.mapValues(\.count), " 来源：", Dictionary(grouping: rows.map(\.o)) { $0 }.mapValues(\.count)) }
        if local, seed == 1 {
            let named = rows.filter { $0.q != nil }
            let control = rows.filter { $0.k == "control" }
            check((5...30).contains(control.count) && control.allSatisfy { $0.o == "web" } && rows.allSatisfy { ($0.o == "web") == ($0.webRank != nil) }, "留了网页原序对照（\(control.count) 条），网页来的都记了原来排第几")
            check(rows.filter { $0.w?.count == 6 && $0.l != nil && $0.g != nil }.count >= 290 && named.count == rows.filter { $0.o == "related" }.count, "每条都记了为什么挑中、候选里有什么；相关视频记了照着哪类找的")
            check(named.contains { $0.q!.hasPrefix("old:") } && !named.contains { $0.q == "?" }, "分得清是照着刚看的还是以前喜欢的找来的")
            let v = DYFeedSummary.variety(rows)!
            print("  统计页会显示：\(String(format: "%.1f", v.kinds)) 种，同类最多 \(v.most) 条")
            let url = await plan.exportStats(), box = try! JSONSerialization.jsonObject(with: Data(contentsOf: url!)) as! [String: Any]
            print("  导出 \(rows.count) 条：\((try! Data(contentsOf: url!)).count / 1000) KB，", box["session"]!, box["settings"]!)
            check((box["taste"] as! [String: Any]).count > 20 && !(box["loved"] as! [String: Any]).isEmpty && (box["notes"] as! [String: Any]).count >= 20, "导出文件里有喜好、设置和字段说明")
        }
        plan.clearStats()
        out.items = Array(model.items.prefix(steps)); out.pages = bridge.pages
        return out
    }
    var hits: [(local: Bool, rate: Double)] = []
    func type(_ a: DYAweme) -> String { a.categories?.dropFirst().first ?? "-" }
    func whole(_ a: DYAweme) -> String { a.categories?.first ?? "-" }
    /// 每 n 条里：平均有几种、同一种最多几条
    func spread(_ l: [DYAweme], _ n: Int, _ key: (DYAweme) -> String) -> (kinds: Double, worst: Int) {
        var sum = 0, worst = 0, c = 0
        for i in 0...(l.count - n) { let g = Dictionary(grouping: l[i..<(i + n)], by: key); sum += g.count; worst = max(worst, g.values.map(\.count).max()!); c += 1 }
        return (Double(sum) / Double(c), worst)
    }
    func share(_ f: ArraySlice<Double>, _ v: Double) -> Int { Int(100 * Double(f.filter { $0 == v }.count) / Double(f.count)) }
    // 单独一次运行只看一组「换口味」：第 150 条起，原来喜欢的变讨厌、讨厌的变喜欢（脚本里几组一起跑）
    if CommandLine.arguments.count > 2 {
        let x = await run(true, seed: UInt64(CommandLine.arguments[2])!, person: Person(loves: ["萌宠"], hates: ["随拍"]), flipAt: 150, steps: 400)
        print("FLIP", [50..<150, 150..<200, 200..<300, 300..<400].map { "\(share(x.feel[$0], 1)) \(share(x.feel[$0], -1))" }.joined(separator: " "))
        exit(0)
    }
    let me = Person(loves: ["萌宠", "美食", "竞技体育", "射击游戏"], hates: ["影视", "旅游", "音乐"])
    var web = [Double](repeating: 0, count: 9), loc = web
    for s in UInt64(1)...4 {
        for local in [false, true] {
            let x = await run(local, seed: s, person: me), l = Array(x.items[60...])
            // 看得久之后的 10 条里，同一大类比平时多了几成
            var jump = 0.0, n = 0.0
            for i in 60..<288 where x.parts[i] >= 0.9 {
                let k = whole(x.items[i]), after = x.items[(i + 1)...(i + 10)].filter { whole($0) == k }.count
                jump += Double(after) / 10; n += 1
            }
            let back = stride(from: 60, to: 300, by: 60).map { i in Double(oldLoves.filter { o in x.items[i..<(i + 60)].contains { type($0) == o } }.count) / 3 }
            var v = [Double(share(x.feel[60...], 1)), Double(share(x.feel[60...], -1))]
            v += [spread(l, 20, type).kinds, spread(l, 20, whole).kinds, Double(spread(l, 10, whole).worst)]
            v.append(100 * jump / max(n, 1))
            v.append(100 * back.reduce(0, +) / Double(back.count))
            v.append(100 * x.parts[60...].reduce(0, +) / 240)
            v.append(Double(x.pages))
            for i in v.indices { if local { loc[i] += v[i] / 4 } else { web[i] += v[i] / 4 } }
        }
    }
    for (i, n) in ["喜欢的 %", "不喜欢的 %", "20 条里小类几种", "20 条里大类几种", "10 条里同大类最多", "看得久之后 10 条里同大类 %", "以前喜欢的类型每 60 条里还出现 %", "平均看完几成 %", "拉了几页"].enumerated() {
        print("  \(n)：网页 \(String(format: "%.1f", web[i]))  本地 \(String(format: "%.1f", loc[i]))")
    }
    check(loc[0] > web[0] * 1.5 && loc[1] * 2 < web[1], "越刷越准：喜欢的多一半以上，不喜欢的少一半以上")
    check(loc[7] > web[7] * 1.2, "算上会腻，还是比网页推荐看得多")
    check(loc[2] >= 11 && loc[3] >= 8.5 && loc[4] <= 4, "没有越刷越窄")
    check(loc[5] < 25, "看久一条，不会马上连着推一串同类的")
    check(loc[6] > 80, "以前喜欢的没被忘掉")   // 补货会随机抽旧喜欢，同一版在 85–92 之间；网页推荐约 56
    check(loc[8] <= web[8] * 3 + 12, "多拉的页数有上限")
    let rates = hits.map { "\($0.local ? "本地" : "网页") \(Int($0.rate * 100))%" }
    print("  猜得准不准（50% 是瞎猜）：", rates)
    check(hits.count == 8 && hits.allSatisfy { $0.rate > 0.55 }, "有固定口味的人，打分比瞎猜准")
    var qs = [0.0, 0, 0, 0]
    for s in UInt64(1)...4 { let x = await run(true, seed: s, person: me, asking: true); qs[0] += Double(share(x.feel[60...], 1)) / 4; qs[1] += Double(share(x.feel[60...], -1)) / 4; qs[2] += Double(x.asked) / 4; qs[3] += spread(Array(x.items[60...]), 20, type).kinds / 4 }
    print("  照实回答提问（300 条问 \(String(format: "%.1f", qs[2])) 次）：喜欢的 \(qs[0])%，不喜欢的 \(qs[1])%，20 条里 \(String(format: "%.1f", qs[3])) 种")
    check(qs[2] >= 5 && qs[2] <= 12 && qs[0] >= loc[0] - 3 && qs[1] <= loc[1] + 3 && qs[3] >= 11, "300 条只问几次，答了不会变差")
    let auto2 = await run(true, seed: 5, person: Person(loves: [], hates: []), autoplay: true)
    check(Set(auto2.items[100...].map(type)).count >= 12, "一直自动连播也不会只剩几种")

    // 换回网页推荐
    let model = DYFeedModel(defaults: UserDefaults(suiteName: "local-feed-x")!), w = World(77), bridge = DouyinBridge()
    bridge.page = { (0..<10).map { _ in w.one() } }
    let plan = DYLocalFeed(directory: tmp, account: { "x" }); DYFeedModel.planner = plan
    await model.loadMore(bridge); await model.loadMore(bridge)
    check(!model.pool.isEmpty, "本地推荐攒着候选")
    let before = model.items.count
    UserDefaults.standard.set("web", forKey: DYFeedSource.key)
    let old = Set(model.pool.map(\.id))
    await model.loadMore(bridge)
    check(model.items.count > before && !model.items[before...].contains { old.contains($0.id) }, "换回网页推荐：按抖音给的顺序放新的")
    UserDefaults.standard.removeObject(forKey: DYFeedSource.key)
} }
'''
MIX = "随拍/人物随拍,18,0;随拍/生活记录,15,9;影视/影视剪辑,13,13;萌宠/宠物猫,12,1;音乐/音乐演唱,11,6;影视/影视解说,10,10;二次元/二次元内容,7,5;旅游/旅行摄影,7,0;旅游/旅行vlog,5,5;剧情演绎/剧情,4,4;萌宠/其他动物,4,0;萌宠/宠物狗,4,1;人文社科/人文艺术,3,1;人文社科/传统文化,3,0;舞蹈/专业舞蹈,3,0;二次元/二次元衍生,2,1;游戏/射击游戏,2,2;科技/科技周边,2,0;美食/美食探店,2,2;随拍/摄影,2,1;个人管理/情感心理,1,0;个人管理/职场技能,1,1;亲子/亲子日常,1,0;休闲/开箱,1,1;体育/极限运动,1,0;体育/水雪上运动,1,1;体育/竞技体育,1,0;居家/装修设计,1,0;时尚/穿搭,1,1;明星八卦/明星随拍资讯,1,1;校园教育/K12教育,1,0;游戏/动作游戏,1,1;游戏/吃鸡类,1,1;科技/行业资讯,1,0;综艺/普通综艺,1,1;美食/美食展示,1,0;美食/美食测评,1,1;美食/美食知识,1,1;舞蹈/手势舞类,1,0"
MAIN = MAIN.replace("@MIX@", MIX)
swiftc = shutil.which("swiftc") or "D:/tool/Swift/bin/swiftc.exe"
with tempfile.TemporaryDirectory(ignore_cleanup_errors=True) as t:
    t = pathlib.Path(t); (t / "T.swift").write_text(STUBS + MODEL + MAIN, encoding="utf-8")
    b = subprocess.run([swiftc, "-O", "-swift-version", "5", "-parse-as-library", "-o", str(t / "t.exe")] + [str(R / n) for n in ("DYTaste.swift", "DYFeedStats.swift", "DYDislikeReason.swift", "DYFeedAsk.swift", "DYPicture.swift", "DYInterestMap.swift", "DYLocalFeed.swift", "DYShortMix.swift", "DYHashtag.swift", "DYHashtagFilter.swift")] + [str(t / "T.swift")],
                       capture_output=True, text=True, encoding="utf-8", errors="replace")
    if b.returncode: print("FAIL 编译", "\n".join(l for l in (b.stdout + b.stderr).splitlines() if "error:" in l)[-4000:]); sys.exit(1)
    r = subprocess.run([str(t / "t.exe"), str(t / "taste")], capture_output=True, text=True, encoding="utf-8", errors="replace"); print(r.stdout, end=""); bad = r.returncode != 0
    if bad: print("\n".join([l for l in r.stderr.splitlines() if "Fatal" in l or " at " in l][:12]), r.stderr[-300:])
    # 换口味：一组样本碰巧适应得快或慢都有，用 8 组看趋势
    def flip(seed):
        (t / f"flip{seed}").mkdir()
        r = subprocess.run([str(t / "t.exe"), str(t / f"flip{seed}"), str(seed)], capture_output=True, text=True, encoding="utf-8", errors="replace")
        line = [l for l in r.stdout.splitlines() if l.startswith("FLIP ")]
        if r.returncode or not line: print(f"换口味第 {seed} 组没跑完", [l for l in r.stdout.splitlines() if l.startswith("FAIL")], r.stderr[-300:]); return None
        return [int(v) for v in line[0].split()[1:]]
    with concurrent.futures.ThreadPoolExecutor(4) as e: flips = list(e.map(flip, range(9, 17)))
def has(ok, m):
    global bad
    print(("PASS " if ok else "FAIL ") + m); bad |= not ok
done = [f for f in flips if f]
has(len(done) == len(flips), "换口味 8 组都跑完、没有报错")
if done:
    m = [sum(f[i] for f in done) / len(done) for i in range(8)]
    print("  换口味（8 组平均，新口味 / 旧口味各占百分之几）：换之前 %.0f/%.0f，换后 1–50 条 %.0f/%.0f，51–150 条 %.0f/%.0f，151–250 条 %.0f/%.0f" % (m[1], m[0], *m[2:]))
    print("  各组最后 100 条：", " ".join(f"{f[6]}/{f[7]}" for f in done))
    has(m[2] - m[3] < m[4] - m[5] < m[6] - m[7], "一直看新口味，推荐逐段往新口味转")
    has(m[6] >= 25 and m[6] >= 3 * m[1] and m[7] <= 0.85 * m[0], "真的换了口味，新口味明显变多、旧口味明显变少")
    has(all(f[6] > f[7] for f in done), "每一组最后都是新口味比旧口味多")
h, lc, w, x, s, a, more, sig = (read(n) for n in ("DYRecommendFeedHost.swift", "DYFeedLifecycle.swift", "DYWatchSync.swift", "DouyinExtras.swift", "DYSettingsScreen.swift", "DouDuoApp.swift", "DouyinBridge+More.swift", "DYWatchSignals.swift"))
has("DYFeedModel.planner = DYLocalFeed.shared" in a, "启动时接上")
has("DYLocalFeed.shared.watched(item, played: left.played, finished: left.finished || looked, auto: left.auto, pages: max(left.pages, 1), feed: feed)" in w and "interest(item, strong: false, auto: left.auto)" in w and "played: w.played" in sig, "看了多久接上")
has("DYLocalFeed.shared.act(item, .like)" in x and ".collect)" in f and "DYLocalFeed.shared.dislike(feed.items[i], reasons, played: DYWatchSignals.shared.played(id))" in h and "act(host.current, .comment)" in lc and "if follow { DYLocalFeed.shared.followed(uid) }" in more, "点赞、收藏、不感兴趣、看评论、关注都接上")
fc = h[h.index("func focusCurrent()"):h.index("func planAhead()")]
has("guard feed.plan == nil else { Task { await planAhead() }; return }" in fc, "先起播、记完上一条再挑后面的")
has("DYLocalFeed.shared.save()" in lc, "退到后台时存盘")
has("(Array.isArray(a.video_tag) ? a.video_tag : []).filter(Boolean)" in f, "取抖音的分类")
has('Picker("推荐来源", selection: $feedSource)' in s and "DYTasteScreen()" in s, "设置里能切换、能看喜好")
has("bridge.leftVideo(last, feed: true)" in h and w.count("feed: true") == 0, "只有推荐页的进统计")
has(h.count("DYWatchSignals.shared.autoNext(") == 3 and x.count("DYWatchSignals.shared.autoNext(id)\n") == 2, "播完自动切、小窗连播切走的都打了记号")
has("DYFeedStatsScreen()" in s, "设置里能看统计")
ask = read("DYFeedAskPage.swift")
has("if !cancelled { host.confirmDislike(target.id, picks) }" in ask and ".modifier(DYDislikePrompt(host: host, feed: feed))" in lc, "不感兴趣先弹窗问，关掉才拿走；点错了不算")
has(f.count("if item.isAsk {\n                        DYFeedAskPage(") == 2 and "await host.offerAsk()" in ask, "两种界面都能放提问页")
rw = h[h.index("func reportWatch(old"):]
has(rw.index("guard !item.isAsk else { return DYFeedAsk.shared.shown(new) }") < rw.index("DYSeenHistory.shared.mark(new)") < rw.index("await bridge.reportWatch("), "提问页不当成视频报给抖音")
has("!id.hasPrefix(DYFeedAsk.prefix)" in h and "feed.items.filter { !$0.isAsk }" in h and "feed.items.dropFirst(i + 1).filter { !$0.isAsk }" in h, "提问页不存进会话，也不去查地区、下载")
pn = h[h.index("func playNext(after id"):]
has(pn.index("feed.dropAsk(after: i)") < pn.index("nextAutoItem(after: i)") and "feed.dropAsk(after: i)" in h[h.index("func pipNext("):h.index("func pipSettle(")], "自动连播、小窗连播跳过提问页")
has(f.count("current?.isAsk != true") == 2, "提问页没有评论区")
has('Picker("刷推荐时问一问", selection: $askRate)' in s, "设置里能关掉提问")
gal = read("DYGalleryMusic.swift")
has(f.count("itemID: item.id,\n                               onEnded: autoNext ? onEnded : nil)") == 2, "两种界面的图集都会计时；开着自动连播会接着往下放")
fo = gal[gal.index("private func follow() async"):gal.index("private func prefetch()")]
has("applicationState == .active" in fo and "isUncovered(level: coverLevel)" in fo and "!DYCommentPlayback.holdsCurrent" in fo and "!audio.userPaused" in fo, "退到后台、被挡住不计时；看评论、点了暂停不自动翻")
has("(!away || $0.images.isEmpty)" in h, "锁屏听的时候跳过图文")
has('Picker("推荐里放图文", selection: $pictureMix)' in s and 'pictureMix == .off ? "nopic"' in lc and ".task(id: filterKey)" in lc and "用你的账号在后台搜几次图文" in s, "设置里能调，说明会在后台搜")
has('"douyin_picture_mix_v1"' in f and '"douyin_picture_mix_v1"' in read("DYShortMix.swift"), "开关的键两处一致")
src = read("DYPicture.swift") + read("DYFeedAsk.swift") + read("DYDislikeReason.swift") + ask + read("DYTaste.swift") + read("DYLocalFeed.swift") + read("DYFeedStats.swift") + read("DYFeedStatsScreen.swift")
has("http" not in src and "'POST'" not in src and "URLSession" not in src, "喜好只存本机，不往外发")
sys.exit(bad)
