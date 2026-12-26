#!/usr/bin/env python3
"""推荐里混入短视频：编译真实 DYShortMix.swift 跑一遍，再检查接线。不碰网络。"""
import pathlib, shutil, subprocess, sys, tempfile
R = pathlib.Path(__file__).resolve().parent.parent / "DouDuo"
read = lambda n: (R / n).read_text(encoding="utf-8")
MAIN = r'''
struct DYAweme { let id: String; var duration = 30.0; var images: [String] = []; var play: String? = "u"; var isAd: Bool? = nil
    var live: Int? = nil; var isTrial = false; var author = Author(); struct Author { var uid: String? = nil } }
enum DYLiveModel { static func log(_ s: String) {} }
enum DYFeedModel { nonisolated(unsafe) static var isSeen: (String) -> Bool = { _ in false } }
enum DYListKind { case like }
typealias Page = (items: [DYAweme], cursor: String, hasMore: Bool)
struct Fail: Error {}
@MainActor final class DouyinBridge {
    var follow: [Page] = []; var likes: [DYAweme] = []; var related: [String: [DYAweme]] = [:]
    var cursors: [String] = []; var asked: [String] = []; var likeCalls = 0; var during: (() -> Void)?
    func followFeed(cursor: String) async throws -> Page { cursors.append(cursor); if follow.isEmpty { throw Fail() }; return follow.removeFirst() }
    func myList(_ k: DYListKind, cursor: String) async throws -> Page { likeCalls += 1; return (likes, "0", false) }
    func relatedVideos(_ id: String) async throws -> [DYAweme] { asked.append(id); during?(); return related[id] ?? [] }
}
@main struct T { @MainActor static func main() async {
    func check(_ ok: Bool, _ m: String) { print((ok ? "PASS " : "FAIL ") + m); if !ok { exit(1) } }
    func v(_ id: String, _ d: Double = 30, by u: String? = nil) -> DYAweme { DYAweme(id: id, duration: d, author: .init(uid: u ?? "u" + id)) }
    func recs(_ n: Int, _ p: String = "r") -> [DYAweme] { (0..<n).map { v("\(p)\($0)", 600) } }
    let all: @MainActor ([DYAweme]) -> [DYAweme] = { $0 }
    let t0 = Date(timeIntervalSince1970: 1_000_000)

    check(DYShortMix.isShort(v("a", 90)) && !DYShortMix.isShort(v("a", 91)) && !DYShortMix.isShort(v("a", 0)), "1 分半以内才算短视频")
    check(!DYShortMix.isShort(DYAweme(id: "a", images: ["i"])) && !DYShortMix.isShort(DYAweme(id: "a", isAd: true))
          && !DYShortMix.isShort(DYAweme(id: "a", live: 1)) && !DYShortMix.isShort(DYAweme(id: "a", play: nil)), "图文、广告、直播、没地址的不混")

    // 关注 + 相关都有货
    let m = DYShortMix(), b = DouyinBridge()
    b.follow = [((0..<12).map { v("f\($0)") } + [v("flong", 300), v("fseen")], "c1", true)]
    b.related["s"] = (0..<12).map { v("k\($0)") } + [v("klong", 300), v("s")]
    m.interest(v("long", 300), strong: true); m.interest(v("s"), strong: false)
    await m.refill(b, now: t0, level: .off)
    check(b.cursors.isEmpty && b.asked.isEmpty, "关掉就不发请求")
    await m.refill(b, now: t0, level: .normal, seen: { $0 == "fseen" })
    check(b.cursors == ["0"] && b.asked == ["s"] && b.likeCalls == 0, "拿看完的短视频去找，长视频不找")
    check(m.weave(recs(20), after: [], excluding: [], level: .off, allow: all).count == 20, "关掉不混")
    let out = m.weave(recs(21), after: [], excluding: [], level: .normal, allow: all)
    let mixed = out.filter { !$0.id.hasPrefix("r") }.map(\.id)
    check(out[0].id == "r0" && mixed.count == 9, "每 10 条混 3 条，第一条不混")
    check(out.filter { $0.id.hasPrefix("r") }.map(\.id) == recs(21).map(\.id), "推荐的原顺序不变，一条不少")
    check(mixed.filter { $0.hasPrefix("k") }.count == 5 && mixed.filter { $0.hasPrefix("f") }.count == 4 && Set(mixed).count == 9, "相关和关注轮着来，不重复")
    check(!zip(out, out.dropFirst()).contains { !$0.id.hasPrefix("r") && !$1.id.hasPrefix("r") }, "混进来的不挨着")
    check(!mixed.contains("flong") && !mixed.contains("klong") && !mixed.contains("fseen") && !mixed.contains("s"), "长的、看过的、原视频自己不混")
    check(m.status == "本次已混入相关 5 条、关注 4 条", "设置里的条数")
    // 照着找来的：光看完不接着找，点赞才找
    let k = v(mixed.first { $0.hasPrefix("k") }!)
    m.interest(k, strong: false)
    await m.refill(b, now: t0.addingTimeInterval(60), level: .normal)
    check(b.asked == ["s"], "照着找来的光看完不接着找，免得越刷越窄")

    // 图文：单独放，按设置的间隔插进去
    func g(_ id: String) -> DYAweme { DYAweme(id: id, duration: 0, images: ["i", "j"], play: nil, author: .init(uid: "u" + id)) }
    let pk = DYPictureMix.key; UserDefaults.standard.set("many", forKey: pk)
    let w = DYShortMix(), wb = DouyinBridge()
    wb.follow = [((0..<4).map { g("g\($0)") } + [v("f1"), DYAweme(id: "gad", images: ["i"], isAd: true)], "0", false)]
    wb.related["s"] = [v("k1"), g("h1"), g("h2")]
    w.interest(v("s"), strong: true)
    await w.refill(wb, now: t0, level: .normal)
    check(w.counts["follow_pics"] == 4 && w.counts["related_pics"] == 2, "关注、相关推荐里的图文留着，广告不要")
    let wl = w.weave(recs(12), after: [], excluding: [], level: .normal, allow: all), at = wl.indices.filter { !wl[$0].images.isEmpty }
    check(at.first! >= 2 && zip(at, at.dropFirst()).allSatisfy { $1 - $0 >= 3 } && at.count >= 4 && wl.filter { $0.id.hasPrefix("r") }.count == 12, "用抖音网页推荐时也混图文，隔开放，推荐一条不少")
    // 拿图文去找相关的：空手回来三次就算了，不耽误视频
    let y = DYShortMix(), yb = DouyinBridge()
    for i in 0..<5 { y.interest(g("p\(i)"), strong: true) }
    y.interest(v("vid"), strong: false); yb.related["vid"] = [v("z")]
    for i in 0..<8 { await y.refill(yb, now: t0.addingTimeInterval(Double(i) * 20), level: .normal); if i == 3 { y.interest(g("late"), strong: true) } }
    check(yb.asked.contains("vid") && !yb.asked.contains("late") && Set(yb.asked).count == yb.asked.count, "图文找不到相关的：不重试，后面不再拿图文去找，视频照常找")
    UserDefaults.standard.set("off", forKey: pk)
    let u = DYShortMix(), ub = DouyinBridge(); ub.follow = [([g("g1"), v("f1")], "0", false)]
    await u.refill(ub, now: t0, level: .normal)
    check(u.drainPictures(9).isEmpty && !u.weave(recs(9), after: [], excluding: [], level: .normal, allow: all).contains { !$0.images.isEmpty }, "设成不放就不留")
    UserDefaults.standard.removeObject(forKey: pk)

    // 屏蔽词、已在列表和候选池里的、同作者
    let n = DYShortMix(), c = DouyinBridge()
    c.follow = [([v("bad"), v("have"), v("queued"), v("same", by: "ux"), v("good")], "0", false)]
    await n.refill(c, now: t0, level: .many)
    let got = n.weave([v("x1", 600, by: "ux"), v("x2", 600, by: "ux")], after: [v("have", 600)], excluding: ["queued"], level: .many) { $0.filter { $0.id != "bad" } }
    check(got.map(\.id) == ["x1", "good", "x2"], "屏蔽的、列表里已有的、挨着同作者的都跳过")
    let count = c.cursors.count
    await n.refill(c, now: t0.addingTimeInterval(60), level: .many)
    check(c.cursors.count == count, "关注翻到底了，先不反复拉")
    await n.refill(c, now: t0.addingTimeInterval(1801), level: .many)
    check(c.cursors.last == "0" && c.cursors.count == count + 1, "半小时后从最新的重新看")

    // 没取到：越等越久，原来的推荐照放
    let e = DYShortMix(), d = DouyinBridge()
    e.interest(v("p1"), strong: false); e.interest(v("p2"), strong: true)
    await e.refill(d, now: t0, level: .normal)
    check(d.asked == ["p2"], "点赞的优先拿去找")
    await e.refill(d, now: t0.addingTimeInterval(20), level: .normal)
    check(d.asked == ["p2"], "没取到先等一等")
    await e.refill(d, now: t0.addingTimeInterval(31), level: .normal)
    check(d.asked == ["p2", "p1"], "换一条再试")
    await e.refill(d, now: t0.addingTimeInterval(80), level: .normal)
    check(d.asked.count == 2, "连着没取到，等得更久")
    await e.refill(d, now: t0.addingTimeInterval(100), level: .normal)
    check(d.asked == ["p2", "p1", "p2"] && d.cursors.count == 1, "没取到的过会儿还能再试；关注失败 10 分钟内不再拉")
    check(e.weave(recs(10), after: [], excluding: [], level: .many, allow: all).map(\.id) == recs(10).map(\.id), "没货就照常放推荐")

    // 刚打开：从喜欢里挑
    let g = DYShortMix(), h = DouyinBridge()
    h.likes = [v("l1"), v("llong", 400)]; h.related["l1"] = [v("z1"), v("z2")]
    await g.refill(h, now: t0, level: .normal)
    check(h.asked == ["l1"] && h.likeCalls == 1, "刚打开从喜欢的短视频找")
    g.disliked("l1")
    let one = g.weave(recs(3), after: [], excluding: [], level: .normal, allow: all).first { $0.id.hasPrefix("z") }!
    g.disliked(one.id)
    check(!g.weave(recs(9, "q"), after: [], excluding: [], level: .many, allow: all).contains { $0.id.hasPrefix("z") }, "不感兴趣：一起找来的也不要了")

    // 换账号：路上的请求作废
    let r = DYShortMix(), o = DouyinBridge()
    r.interest(v("old"), strong: true); o.related["old"] = [v("y1")]; o.during = { r.reset() }
    await r.refill(o, now: t0, level: .normal)
    check(r.weave(recs(9), after: [], excluding: [], level: .many, allow: all).count == 9, "换账号后不接上个账号的")
    o.during = nil; r.interest(v("old"), strong: true)
    await r.refill(o, now: t0, level: .normal)
    check(o.asked.count == 2 && r.weave(recs(9), after: [], excluding: [], level: .many, allow: all).count == 10, "换账号后还能照常找")
} }
'''
swiftc = shutil.which("swiftc") or "D:/tool/Swift/bin/swiftc.exe"
with tempfile.TemporaryDirectory(ignore_cleanup_errors=True) as t:
    t = pathlib.Path(t); (t / "T.swift").write_text("import Foundation\n" + MAIN, encoding="utf-8")
    b = subprocess.run([swiftc, "-swift-version", "5", "-parse-as-library", "-o", str(t / "t.exe"), str(R / "DYShortMix.swift"), str(t / "T.swift")], capture_output=True, text=True, encoding="utf-8", errors="replace")
    if b.returncode: print("FAIL 编译", (b.stdout + b.stderr)[-3000:]); sys.exit(1)
    r = subprocess.run([str(t / "t.exe")], capture_output=True, text=True, encoding="utf-8", errors="replace"); print(r.stdout, end=""); bad = r.returncode != 0
def has(ok, m):
    global bad
    print(("PASS " if ok else "FAIL ") + m); bad |= not ok
f, x, h, w, s, a, j = (read(n) for n in ("DouyinFeedView.swift", "DouyinExtras.swift", "DYRecommendFeedHost.swift", "DYWatchSync.swift", "DYSettingsScreen.swift", "DouDuoApp.swift", "DYNativeJS.swift"))
load = f[f.index("    func loadMore(_ bridge: DouyinBridge, want asked: Int? = nil) async {"):f.index("    func reset() { items = []; hasMore = true")]
has("fill(" not in load and load.count("place(") == 4, "拉推荐都走穿插")
pl = f[f.index("private func place(_ asked"):]
has(pl.index("guard !landscapeOnlyActive else {") < pl.index("Self.mixIn(added"), "只看横屏时不混")
has("DYFeedModel.mixIn = { DYShortMix.shared.weave(" in a, "启动时接上")
has("DYWatchSignals.shared.reset(); DYShortMix.shared.reset()" in f, "换账号清空")
has("DYShortMix.shared.refill(bridge, level: feed.plan == nil ? .current : .normal)" in h[h.index("func focusCurrent()"):h.index("func refillIfStuck")], "换条时备货")
has("DYShortMix.shared.disliked(id)" in h and "DYShortMix.shared.interest(item, strong: false, auto: left.auto)" in w and "DYShortMix.shared.interest(item, strong: true)" in x and "DYShortMix.shared.interest(self.items.first" in f, "看完、点赞、收藏、不感兴趣都接上")
rj = x[x.index("static let relatedJS"):x.index("static let emojiJS")]
has("'/aweme/v1/web/aweme/related/?'" in rj and "'GET'" in rj and "POST" not in rj, "只用网页版的只读接口")
has('name.contains("/aweme/related/")' in j, "原生请求空着回时换网页再取一次")
has('Picker("混入短视频", selection: $shortMix)' in s and "DYShortMix.shared.status" in s, "设置项和条数")
sys.exit(bad)
