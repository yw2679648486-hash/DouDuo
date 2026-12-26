#!/usr/bin/env python3
"""优先竖屏短视频、排入时的快照：编译真实的 DYTaste / DYLocalFeed / DYFeedStats 和推荐列表模型跑一遍。不碰网络。"""
import pathlib, shutil, subprocess, sys, tempfile
ROOT = pathlib.Path(__file__).resolve().parent.parent
R = ROOT / "DouDuo"
read = lambda n: (R / n).read_text(encoding="utf-8")
# 和 test_local_feed.py 用同一套假接口、同一段真实代码
box = {"__file__": __file__}
exec((ROOT / "scripts/test_local_feed.py").read_text(encoding="utf-8").split("MAIN = r'''")[0], box)
MAIN = r'''
func v(_ id: String, _ c: [String] = ["随拍", "生活"], _ d: Double = 30, w: Double = 1080, h: Double = 1920, by u: String? = nil, topics: [String]? = nil) -> DYAweme {
    var a = DYAweme(id: id, desc: "", width: w, height: h, duration: d, play: "u", cover: nil, images: [],
        author: .init(name: "n", avatar: nil, secUid: "s", uid: u ?? "u" + id), stats: .init(digg: 10000, comment: 0, collect: 0, share: 0), music: "", userDigged: nil, isCollect: nil, hashtagNames: topics)
    a.categories = c; return a
}
@main struct T { @MainActor static func main() async {
    setvbuf(stdout, nil, _IONBF, 0)
    func check(_ ok: Bool, _ m: String) { print((ok ? "PASS " : "FAIL ") + m); if !ok { exit(1) } }
    let t0 = Date(timeIntervalSince1970: 1_798_000_000), all: @MainActor ([DYAweme]) -> [DYAweme] = { $0 }
    let tmp = URL(fileURLWithPath: CommandLine.arguments[1]), std = UserDefaults.standard
    func on(_ v: Bool) { std.set(v, forKey: DYTallShort.key) }
    std.removeObject(forKey: DYTallShort.key); std.removeObject(forKey: DYFeedSource.key); std.set(false, forKey: DYLocalFeed.portraitKey); std.set(false, forKey: DYLocalFeed.landscapeKey)
    check(!DYTallShort.isOn, "默认关")

    // —— 哪些有资格 ——
    typealias S = DYTallShort
    check(S.fits(v("a")) && S.fits(v("a", ["x"], 90)) && !S.fits(v("a", ["x"], 90.35)) && !S.fits(v("a", ["x"], 0)), "90 秒以内才算，90.35 秒不四舍五入，没时长的不算")
    check(!S.fits(v("a", w: 1080, h: 1134)) && S.fits(v("a", w: 1080, h: 1135)) && !S.fits(v("a", w: 0, h: 1920)) && !S.fits(v("a", w: 1920, h: 1080)), "高超过宽的 1.05 倍才算竖；没尺寸、横的不算")
    var ad = v("a"); ad.isAd = true; var pic = v("a"); pic = DYAweme(id: "p", desc: "", width: 1080, height: 1920, duration: 0, play: nil, cover: nil, images: ["i"], author: pic.author, stats: pic.stats, music: "", userDigged: nil, isCollect: nil)
    check(!S.fits(ad) && !S.fits(pic), "广告、图文不算")
    check(S.bonus(liking: -0.2, cap: 0.35) == 0 && S.bonus(liking: -0.5, cap: 0.35) == 0 && abs(S.bonus(liking: -0.1, cap: 0.35) - 0.175) < 1e-9 && S.bonus(liking: 0, cap: 0.35) == 0.35 && S.bonus(liking: 1, cap: 0.35) == 0.35, "喜好 −0.2 以下不加，到 0 慢慢加满，最多 0.35")

    // —— 排出来 ——
    var uid = "a"
    func feed() -> DYLocalFeed { DYLocalFeed(directory: tmp, account: { uid }) }
    func arrange(_ f: DYLocalFeed, _ pool: [DYAweme], _ n: Int, now: Date = t0) -> [String] {
        Array(f.arrange(pool, after: [], count: n, now: now, level: .off, mix: .off, seen: { _ in false }, allow: all).prefix(n)).map(\.id)
    }
    // 每种类型一横一竖，别的都一样
    let pool = (0..<12).flatMap { i in [v("w\(i)", ["类\(i)", "小\(i)"], 60, w: 1920, h: 1080), v("t\(i)", ["类\(i)", "小\(i)"], 60)] }
    let plain = arrange(feed(), pool, 10); on(true); let tall = arrange(feed(), pool, 10)
    check(tall.filter { $0.hasPrefix("t") }.count > plain.filter { $0.hasPrefix("t") }.count && tall.prefix(4).allSatisfy { $0.hasPrefix("t") }, "开了以后，差不多的竖屏短视频排前面（\(plain.filter { $0.hasPrefix("t") }.count) → \(tall.filter { $0.hasPrefix("t") }.count)）")
    let flatOnly = (0..<8).map { v("w\($0)", ["类\($0)", "小\($0)"], 60, w: 1920, h: 1080) }
    let f1 = arrange(feed(), flatOnly, 6); on(false); let f0 = arrange(feed(), flatOnly, 6)
    check(f1 == f0 && f1.count == 6, "没有竖屏短视频时和没开一样，不会断")
    check(arrange(feed(), pool, 10) == plain, "关掉就完全照旧")
    on(true)
    check(arrange(feed(), [v("long", ["类", "小"], 91), v("flat", ["类2", "小2"], 30, w: 1920, h: 1080)], 2).count == 2, "候选少照样全放")

    // 不喜欢的、刚点过不感兴趣的不加
    uid = "hate"
    var h = feed(); h.load()
    for i in 0..<12 { h.watched(v("h\(i)", ["影视", "剪辑"], 60), played: 1, finished: false, now: t0) }
    let mixPool = [v("bad", ["影视", "剪辑"], 60), v("good", ["美食", "做饭"], 60, w: 1920, h: 1080)]
    check(arrange(h, mixPool, 2).first == "good", "竖的但不爱看的，不会压过横的")
    h.placed([mixPool[0]], how: .pick)
    uid = "once"; h = feed()
    let film = ["影视", "剪辑"]
    for i in 0..<30 { h.watched(v("l\(i)", film, 20), played: 20, finished: true, now: t0) }
    func bonus(_ f: DYLocalFeed, _ a: DYAweme, _ now: Date = t0) async -> Double {
        _ = arrange(f, [a], 1, now: now); f.placed([a], how: .pick)
        f.watched(a, played: 3, finished: false, feed: true, now: now.addingTimeInterval(5))
        return await f.statRows().last { $0.ks != nil }?.ks?.b ?? -1
    }
    var b = await bonus(h, v("q1", film)); check(b > 0.2, "爱看的竖屏短视频加了 \(b) 分，记在统计里")
    h.dislike(v("no", film), [], now: t0)
    b = await bonus(h, v("q2", film)); check(b == 0, "点过不感兴趣（没选原因）的那一类：14 天内不加分，哪怕喜好分还是正的")
    check(h.taste.score(v("q3", film), now: t0) > -0.2, "……只是不加分，不是整类屏蔽")
    b = await bonus(h, v("q4", film), t0.addingTimeInterval(15 * 86400)); check(b > 0, "14 天后恢复")
    h.dislike(v("no2", film, by: "作者"), [], now: t0.addingTimeInterval(15 * 86400)); h.act(v("yes", film), .like, now: t0.addingTimeInterval(15 * 86400 + 60))
    b = await bonus(h, v("q5", film), t0.addingTimeInterval(15 * 86400 + 120)); check(b > 0, "又点了赞：马上恢复")
    b = await bonus(h, v("q6", film, by: "作者"), t0.addingTimeInterval(15 * 86400 + 120)); check(b == 0, "那个作者的还是不加")
    let less = feed(); less.answered(v("w", ["美食", "做饭"]), feel: nil, more: -1, now: t0)
    b = await bonus(less, v("q7", ["美食", "做饭"])); check(b == 0, "说过想少看的不加")

    // —— 探索位最多 0.10 ——
    uid = "explore"; let ex = feed()
    let px = (0..<20).map { v("e\($0)", ["大\($0)", "小\($0)"], 40) }
    let five = arrange(ex, px, 5); ex.placed(px.filter { five.contains($0.id) }, how: .pick)
    for id in five { ex.watched(px.first { $0.id == id }!, played: 3, finished: false, feed: true) }
    let er = await ex.statRows()
    check(er.filter { $0.ks?.k != nil }.count == 1 && er.filter { $0.ks?.k != nil }.allSatisfy { ($0.ks?.b ?? 1) <= 0.1 } && er.filter { $0.ks?.k == nil }.allSatisfy { $0.ks?.b == 0.35 }, "探索的位子最多加 0.10，普通位最多 0.35")

    // —— 快照 ——
    uid = "shot"; let s = feed(); std.set("many", forKey: DYShortMixLevel.key); std.set(true, forKey: DYLocalFeed.portraitKey)
    let a1 = v("s1", ["a", "b"], 90.35), a2 = v("s2", ["c", "d"], 12, w: 1000, h: 1000), a3 = v("s3", ["e", "f"], 12, w: 0, h: 0)
    _ = arrange(s, [a1], 1); s.placed([a1, a2], how: .pick); s.placed([a3], how: .remix, wideOnly: true)
    on(false); std.set("off", forKey: DYShortMixLevel.key); std.set(false, forKey: DYLocalFeed.portraitKey)
    for a in [a1, a2, a3] { s.watched(a, played: 5, finished: false, feed: true) }
    var rows = await s.statRows(); let k = rows.compactMap(\.ks)
    check(k.count == 3 && k[0].w == .pick && k[1].w == .spare && k[2].w == .remix && k[2].l && !k[0].l, "正常挑中、后备补上、重排分得清")
    check(k[0].d == 90350 && !k[0].isTallShort && rows[0].d == 90, "时长记到毫秒，旧字段照旧")
    check(k.map(\.g) == ["tall", "near", "none"] && !k[2].usable, "方向分竖、近方、未知；尺寸不全的不拿来比")
    check(k[0].o && k[0].q && k[0].m > 0 && k[0].v == DYLocalFeed.tuning, "记的是排进去那一刻的设置，之后改了不影响")
    std.removeObject(forKey: DYShortMixLevel.key)
    // 收回再排：旧的不留，不重复算
    uid = "again"; on(true); let g = feed(), a = v("x1", ["a", "b"], 20)
    _ = arrange(g, [a], 1); g.placed([a], how: .pick); g.placed([a], how: .pick)
    check(g.shown[.web] == 1, "同一条登记两次只算一次")
    g.unplaced([a]); g.unplaced([a]); check(g.shown[.web] == 0, "收回两次只退一次")
    on(false); _ = arrange(g, [a], 1); g.placed([a], how: .remix)
    g.watched(a, played: 5, finished: false, feed: true); rows = await g.statRows()
    check(rows.count == 1 && rows[0].ks?.w == .remix && rows[0].ks?.o == false && rows[0].ks?.b == 0, "收回后重排：用新的情况登记")
    let c = v("c1", ["a", "b"], 20); let owe = g.needsMore(100); g.placed([c], how: .cache)
    g.watched(c, played: 5, finished: false, feed: true); rows = await g.statRows()
    check(rows.last?.e == "cache" && rows.last?.ks?.w == .cache && g.needsMore(100) == owe, "启动缓存单独一类，不为它多拉页")

    // —— 接上推荐列表：remix 漏记、保留当前播放 ——
    uid = "model"; on(true)
    let model = DYFeedModel(defaults: UserDefaults(suiteName: "tall-short")!), bridge = DouyinBridge(), plan = feed(); DYFeedModel.planner = plan
    var n = 0; bridge.page = { (0..<10).map { _ in n += 1; return v("m\(n)", ["类\(n % 9)", "小\(n % 9)"], 20, w: n % 2 == 0 ? 1080 : 1920, h: n % 2 == 0 ? 1920 : 1080) } }
    await model.loadMore(bridge); await model.loadMore(bridge)
    let now5 = model.items[0].id, sum = { plan.shown.values.reduce(0, +) }
    check(sum() == model.items.count, "排进列表的都登记了")
    model.portraitMix = true; std.set(true, forKey: DYLocalFeed.portraitKey); model.remix(after: 0)
    check(model.items[0].id == now5 && Set(model.items.map(\.id)).count == model.items.count, "改方向重排：正在放的不动，没有重复")
    check(sum() == model.items.count, "重排后也登记了，没多算没少算（\(sum()) / \(model.items.count)）")
    for a in model.items { plan.watched(a, played: 4, finished: false, feed: true) }
    rows = await plan.statRows()
    check(rows.count == model.items.count && rows.allSatisfy { $0.e == "local" && $0.ks != nil } && rows.contains { $0.ks?.w == .remix } && rows[0].ks?.w == .pick, "重排的在统计里也是本地推荐，看得出是重排的")
    model.replan(after: 0); check(sum() == model.items.count, "喜好变了重挑，也没多算")
    // 只看横屏时
    model.portraitMix = false; std.set(false, forKey: DYLocalFeed.portraitKey)

    // —— 比较只算正常挑中、看过、信息全的 ——
    func row(_ w: DYFeedShot.Way, on: Bool, g: String = "tall", d: Int = 30_000, n: Bool = true, p: Double = 5, t: Int) -> DYFeedRow {
        var r = DYFeedRow(t: t, e: "local", o: "web", k: nil, d: 30, p: p, f: false, r: 0, s: 0)
        r.ks = DYFeedShot(w: w, g: g, d: d, n: n, o: on, m: 0, q: false, l: false, v: 5); return r
    }
    let cmp = DYFeedSummary.compared([row(.pick, on: true, t: 1), row(.pick, on: true, g: "wide", t: 2), row(.pick, on: false, t: 3), row(.pick, on: false, g: "none", t: 4), row(.pick, on: true, n: false, t: 5),
                                      row(.spare, on: true, t: 6), row(.cache, on: true, t: 7), row(.remix, on: true, t: 8), row(.web, on: true, t: 9), row(.pick, on: true, p: 0, t: 10),
                                      DYFeedRow(t: 11, e: "local", o: "web", k: nil, d: 30, p: 5, f: false, r: 0, s: 0)])
    check(cmp.on.count == 2 && cmp.off.count == 1 && cmp.spare.count == 1 && cmp.cache.count == 1 && cmp.remix.count == 1 && cmp.other == 2, "补位、缓存、重排分开；没看的、旧记录、缺信息的不混进来")
    check(DYFeedSummary.tallShort(cmp.on) == 0.5 && DYFeedSummary.tallShort([]) == nil, "竖屏短视频占比")

    // —— 存盘 ——
    let bad = tmp.appendingPathComponent("file-not-dir"); try! FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true); try! Data("x".utf8).write(to: bad)
    uid = "save"; let dir = bad.appendingPathComponent("in"), keep = DYLocalFeed(directory: dir, account: { uid })
    keep.act(v("k1", ["萌宠", "猫"]), .like, now: t0); keep.save()
    check(!FileManager.default.fileExists(atPath: dir.path), "写不进去")
    try! FileManager.default.removeItem(at: bad); keep.save()
    check(DYLocalFeed(directory: dir, account: { uid }).taste == DYTaste() && FileManager.default.fileExists(atPath: dir.appendingPathComponent("save.json").path), "没写成的还留着，下次接着存")
    let back = DYLocalFeed(directory: dir, account: { uid }); back.load()
    check(back.taste.score(v("k2", ["萌宠", "猫"]), now: t0) > 0, "存下来的读得回来")
    var old = try! JSONSerialization.jsonObject(with: JSONEncoder().encode(back.taste)) as! [String: Any]; old["turned"] = nil
    check((try? JSONDecoder().decode(DYTaste.self, from: JSONSerialization.data(withJSONObject: old))) != nil, "174 的喜好文件照样能读")
    for k in [DYTallShort.key, DYLocalFeed.portraitKey, DYLocalFeed.landscapeKey, DYShortMixLevel.key] { std.removeObject(forKey: k) }
} }
'''
swiftc = shutil.which("swiftc") or "D:/tool/Swift/bin/swiftc.exe"
with tempfile.TemporaryDirectory(ignore_cleanup_errors=True) as t:
    t = pathlib.Path(t); (t / "T.swift").write_text(box["STUBS"] + box["MODEL"] + MAIN, encoding="utf-8")
    b = subprocess.run([swiftc, "-swift-version", "5", "-parse-as-library", "-o", str(t / "tallshort.exe")] + [str(R / n) for n in ("DYTaste.swift", "DYFeedStats.swift", "DYDislikeReason.swift", "DYFeedAsk.swift", "DYPicture.swift", "DYInterestMap.swift", "DYLocalFeed.swift", "DYShortMix.swift", "DYHashtag.swift", "DYHashtagFilter.swift")] + [str(t / "T.swift")],
                       capture_output=True, text=True, encoding="utf-8", errors="replace")
    if b.returncode: print("FAIL 编译", "\n".join(l for l in (b.stdout + b.stderr).splitlines() if "error:" in l)[-4000:]); sys.exit(1)
    r = subprocess.run([str(t / "tallshort.exe"), str(t / "taste")], capture_output=True, text=True, encoding="utf-8", errors="replace", timeout=100); print(r.stdout, end=""); bad = r.returncode != 0
    if bad: print(r.stderr[-1500:])
def has(ok, m):
    global bad
    print(("PASS " if ok else "FAIL ") + m); bad |= not ok
s, st, lf = read("DYSettingsScreen.swift"), read("DYFeedStatsScreen.swift"), read("DYLocalFeed.swift")
has('Toggle("优先竖屏短视频", isOn: $tallShort)' in s and "private var tallShort = false" in s and "短视频优先选「关」也照样加分" in s and "竖的图文也占名额" in s, "设置里能开，说明和另外两项互不影响、70% 会算进图文")
has("优先竖屏短视频" in st and "DYFeedSummary.compared(list)" in st, "统计页分开比")
has("DYTallShort" not in read("DYRecommendFeedHost.swift") and "loadMore" not in lf, "不为它多拉页")
sys.exit(bad)
