#!/usr/bin/env python3
"""手机端推荐（匿名实验）：编译真实的 DYPhoneTrial / DYPhoneParser、推荐列表模型和本地推荐，接口用假的。不碰网络。
给一个参数（存下来的接口原文或作品列表 json）就顺便用它验一遍解析；样本不进仓库。"""
import json, pathlib, shutil, subprocess, sys, tempfile
ROOT = pathlib.Path(__file__).resolve().parent.parent
R = ROOT / "DouDuo"
read = lambda n: (R / n).read_text(encoding="utf-8")
box = {"__file__": __file__}
exec((ROOT / "scripts/test_local_feed.py").read_text(encoding="utf-8").split("MAIN = r'''")[0], box)
STUBS = box["STUBS"] + r'''
final class DYPhoneClient { static let shared = DYPhoneClient(); static var online = true
    @MainActor static var asked = 0
    @MainActor func page() async -> (http: Int, body: Data) { Self.asked += 1; return (-1, Data()) } }
'''
MAIN = r'''
func v(_ id: String, _ c: [String] = ["随拍", "生活"]) -> DYAweme {
    var a = DYAweme(id: id, desc: "", width: 1080, height: 1920, duration: 30, play: "u", cover: nil, images: [],
        author: .init(name: "n", avatar: nil, secUid: "s", uid: "u" + id), stats: .init(digg: 10000, comment: 0, collect: 0, share: 0), music: "", userDigged: nil, isCollect: nil)
    a.categories = c; return a
}
/// 一条真实格式的作品
func raw(_ id: Int, _ more: [String: Any] = [:], video extra: [String: Any] = [:]) -> [String: Any] {
    func addr(_ s: String, _ w: Int = 720, _ h: Int = 1280) -> [String: Any] { ["width": w, "height": h, "url_list": ["https://v3.douyinvod.com/\(s)", "https://api-play.amemv.com/aweme/v1/play/?video_id=\(s)"]] }
    var video: [String: Any] = ["width": 720, "height": 1280, "duration": 15300, "play_addr": addr("main"), "play_addr_h264": addr("h264"),
        "origin_cover": ["url_list": ["https://p3.douyinpic.com/o.jpeg"]], "cover": ["url_list": ["https://p3.douyinpic.com/c.jpeg"]],
        "bit_rate": [["gear_name": "normal_720_0", "format": "mp4", "is_h265": 0, "bit_rate": 900_000, "play_addr": addr("a720")],
                     ["gear_name": "adapt_720_1", "format": "mp4", "is_h265": 1, "bit_rate": 800_000, "play_addr": addr("h720")],
                     ["gear_name": "adapt_540_2", "format": "mp4", "is_h265": 2, "bit_rate": 600_000, "play_addr": addr("bvc", 576, 1024)],
                     ["gear_name": "lower_540_0", "format": "mp4", "is_h265": 0, "bit_rate": 300_000, "play_addr": addr("low", 576, 1024)],
                     ["gear_name": "dash_720", "format": "dash", "is_h265": 0, "bit_rate": 2_000_000, "play_addr": addr("dash")]]]
    video.merge(extra) { $1 }
    var a: [String: Any] = ["aweme_id": "\(id)", "desc": "标题 #猫", "create_time": 1_790_000_000, "aweme_type": 0, "region": "CN", "is_ads": false, "video": video,
        "author": ["nickname": "甲", "uid": "7", "sec_uid": "sec", "avatar_thumb": ["url_list": ["https://p3.douyinpic.com/a.jpeg"]]], "music": ["title": "原声"],
        "statistics": ["digg_count": 12, "comment_count": 3, "collect_count": 4, "share_count": 5], "text_extra": [["hashtag_name": "猫"], ["hashtag_name": "猫"], ["hashtag_name": ""]]]
    a.merge(more) { $1 }
    return a
}
func body(_ items: [[String: Any]], code: Any = 0) -> Data { try! JSONSerialization.data(withJSONObject: ["status_code": code, "aweme_list": items]) }
@main struct T { @MainActor static func main() async {
    setvbuf(stdout, nil, _IONBF, 0)
    func check(_ ok: Bool, _ m: String) { print((ok ? "PASS " : "FAIL ") + m); if !ok { exit(1) } }
    let args = CommandLine.arguments, tmp = URL(fileURLWithPath: args[1]), std = UserDefaults.standard

    // —— 解析 ——
    let p = DYPhoneParser.parse(body([raw(1)])), a1 = p.items[0]
    check(p.code == 0 && a1.id == "1" && a1.duration == 15.3 && a1.width == 720 && a1.height == 1280 && a1.isTrial, "认得出一条作品，并打上手机端标记")
    check(a1.play?.contains("/aweme/v1/play/") == true && a1.play?.contains("h720") == true && a1.playAlt?.contains("douyinvod") == true, "先用会跳转的地址，直连的留作备用")
    check(a1.gears?.map(\.res) == [720] && a1.gears?[0].avc?.contains("a720") == true && a1.gears?[0].hevc?.contains("h720") == true, "放不了的编码（_2）、dash、弱网档都不要")
    check(a1.author.name == "甲" && a1.stats.share == 5 && a1.hashtagNames == ["猫"] && a1.publishedAt == 1_790_000_000 && a1.categories == nil, "作者、数字、话题、时间都有；接口没给分类就空着")
    let odd = DYPhoneParser.parse(body([raw(2), raw(2), raw(3, ["is_ads": true]), raw(4, ["raw_ad_data": "x"]), raw(5, ["cell_room": ["a": 1]]), raw(6, ["images": [["a": 1]]]), raw(7, video: ["play_addr": ["url_list": []]]), raw(8, video: ["duration": 0]),
                                        ["aweme_id": "abc"], ["aweme_id": "9"], raw(10, ["cell_room": NSNull(), "images": NSNull(), "raw_ad_data": ""])], code: "0"))
    check(odd.items.map(\.id) == ["2", "10"] && odd.code == 0, "重复、广告、直播、图文、没地址、没时长的都不要")
    check(DYPhoneParser.parse(Data("<html>".utf8)).code == nil && DYPhoneParser.parse(body([], code: 2154)).code == 2154, "不是 json、带错误码都认得出")
    let old = try! JSONSerialization.jsonObject(with: JSONEncoder().encode(v("x"))) as! [String: Any]
    check(old["phoneTrial"] == nil && (try? JSONDecoder().decode(DYAweme.self, from: JSONEncoder().encode(a1)))?.isTrial == true, "别处来的没有这个标记；存下来再读标记还在")
    if args.count > 2 {
        let any = try! JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: args[2])))
        let list = (any as? [String: Any])?["aweme_list"] as? [[String: Any]] ?? any as! [[String: Any]], got = DYPhoneParser.parse(body(list)).items
        check(!got.isEmpty && got.allSatisfy { $0.play?.hasPrefix("http") == true && $0.width > 0 && $0.duration > 0 && !$0.author.name.isEmpty && $0.cover != nil && $0.gears?.isEmpty == false },
              "真实样本 \(list.count) 条 → 不重复、能放的 \(got.count) 条，竖屏短视频 \(got.filter { $0.isTallFrame && $0.duration <= 90 }.count) 条，最高 \(got.compactMap { $0.gears?.first?.res }.max()!)p")
    }

    // —— 关着：一个请求都不发 ——
    typealias P = DYPhoneTrial
    let suite = "phone-trial-test", d = UserDefaults(suiteName: suite)!; d.removePersistentDomain(forName: suite)
    var t = Date(timeIntervalSince1970: 1_798_000_000), asked = 0, online = true, waits: [TimeInterval] = [], seen: Set<String> = [], n = 0
    var next: () -> (Int, Data) = { (200, body([])) }, during: () async -> Void = {}
    let log = DYCheckLog(file: tmp.appendingPathComponent("c.json"), build: "175")
    func make() -> P { P(fetch: { asked += 1; await during(); return next() }, online: { online }, now: { t }, wait: { waits.append($0); await Task.yield() }, seen: { seen.contains($0) }, defaults: d, log: log) }
    func fresh(_ k: Int = 5) -> (Int, Data) { (200, body((0..<k).map { _ in n += 1; return raw(n) })) }
    /// 等后台那趟跑完
    func calm(_ x: P) async { for _ in 0..<400 { if case .loading = x.phase { try? await Task.sleep(for: .milliseconds(5)) } else { break } }; for _ in 0..<20 { await Task.yield() } }
    var x = make(); next = { fresh() }
    check(!x.active && x.phase == .off, "默认关")
    await x.prepare(); check(x.take(4, have: []).isEmpty && asked == 0 && log.rows.isEmpty, "关着：不请求、不给内容、不留记录")
    check(x.status(base: "本地推荐") == "默认关，关着时一个请求都不发", "关着的说明")

    // —— 打开：攒够就停 ——
    d.set(true, forKey: P.key); x.turnedOn(); check(asked == 0, "只拨开关还没请求，回推荐页才开始")
    await x.prepare(); await calm(x)
    check(asked == 2 && x.got == 10 && waits == [P.spacing], "一页 5 条、攒够 6 条就停；两次之间隔 \(P.spacing) 秒")
    var got = x.take(4, have: ["1"]); check(got.map(\.id) == ["2", "3", "4", "5"] && got.allSatisfy(\.isTrial) && x.given == 4, "已经在列表里的不再给")
    check(x.status(base: "本地推荐").contains("匿名拿到 10 条不重复的，已排 4 条") && x.status(base: "本地推荐").contains("放完接着放「本地推荐」"), "写明匿名条数和放完之后放什么")
    x.putBack([got[3]]); check(x.given == 3 && x.take(1, have: []).map(\.id) == ["5"], "收回去的下次先放")
    seen = ["6"]; got = x.take(1, have: []); check(got.map(\.id) == ["7"], "看过的不再给")

    // —— 重复：两次全是重复就停，半小时内不再问 ——
    let same = body([raw(1), raw(2)]); next = { (200, same) }; let before = asked
    got = x.take(9, have: []); await calm(x)
    check(got.map(\.id) == ["8", "9", "10"] && asked == before + 2, "用完去拿，连着两次全是重复就停")
    guard case .resting(.usedUp, let until) = x.phase else { return check(false, "应该停下") }
    check(until.timeIntervalSince(t) == P.rest && x.status(base: "网页推荐").contains("用完了") && x.status(base: "网页推荐").contains("现在放的是「网页推荐」"), "写明用完、现在回退到哪个来源、几点再试")
    for _ in 0..<20 { await x.prepare(); _ = x.take(4, have: []) }; check(asked == before + 2, "停着时怎么划都不再请求")
    x = make(); await x.prepare(); check(asked == before + 2, "重开 App 也接着停")
    d.set(false, forKey: P.key); x.turnedOff(); d.set(true, forKey: P.key); x.turnedOn(); await x.prepare(); check(asked == before + 2, "关了再开也不能绕过")
    t += P.rest + 1; next = { fresh() }; await x.prepare(); await calm(x); check(asked > before + 2 && x.phase == .giving, "到点再试一次")

    // —— 失败、拒绝 ——
    func reset() { d.removeObject(forKey: P.countKey); seen = []; asked = 0; waits = []; x = make() }
    for (name, reply, why, long) in [("没连上", (-1, Data()), P.Why.failed, P.rest), ("500", (500, Data()), .failed, P.rest), ("空页", (200, body([])), .failed, P.rest), ("不是 json", (200, Data("x".utf8)), .failed, P.rest),
                                     ("403", (403, Data()), .refused, P.refused), ("429", (429, Data()), .refused, P.refused), ("业务码不对", (200, body([], code: 2154)), .refused, P.refused)] {
        reset(); next = { reply }; await x.prepare(); await calm(x); await x.prepare()
        guard case .resting(let w, let u) = x.phase else { return check(false, name) }
        check(asked == 1 && w == why && u.timeIntervalSince(t) == long, "\(name)：问一次就停 \(Int(long / 60)) 分钟，不重试")
    }
    reset(); online = false; await x.prepare(); check(asked == 0, "离线时不请求"); online = true
    reset(); var lots = 0; next = { lots += 1; return fresh(1) }
    for _ in 0..<80 { await x.prepare(); await calm(x); _ = x.take(9, have: []); await calm(x) }
    check(asked == P.perDay && x.status(base: "本地推荐").contains("今天的 \(P.perDay) 次请求用完了"), "一天最多 \(P.perDay) 次")
    t += 86400; await x.prepare(); await calm(x); check(asked == P.perDay + P.perRun, "第二天恢复；一趟最多 \(P.perRun) 次")
    t -= 5 * 86400; next = { fresh() }; _ = x.take(9, have: []); await calm(x); check(asked > P.perDay + P.perRun, "手机时间往回调过，不会一直停着")

    // —— 途中关掉 ——
    reset(); next = { fresh() }; during = { d.set(false, forKey: P.key); x.turnedOff() }
    await x.prepare(); for _ in 0..<50 { await Task.yield() }
    check(asked == 1 && x.got == 0 && x.phase == .off && x.take(4, have: []).isEmpty, "拿到一半关掉：迟到的不要，也不再请求")
    during = {}; d.set(true, forKey: P.key); x.turnedOn(); await x.prepare(); await calm(x); check(x.phase == .giving && x.asked == 2, "再打开照常")

    // —— 提示 ——
    typealias F = P.Phase
    check(P.notice(from: .loading, to: .resting(.usedUp, until: t), base: "本地推荐") == "手机端内容用完了（再拿都是重复的），接着放「本地推荐」", "停下时提示一句")
    check(P.notice(from: .off, to: .resting(.failed, until: t), base: "x") == nil && P.notice(from: .resting(.failed, until: t), to: .resting(.failed, until: t), base: "x") == nil && P.notice(from: .loading, to: F.giving, base: "x") == nil, "不重复提示，正常时不提示")
    let kinds = Set(log.rows.map(\.r))
    check(log.rows.allSatisfy { $0.k == .phone && $0.e == "feed" } && kinds.isSuperset(of: [.asked, .got, .repeated, .fallback, .on, .off]), "诊断里请求、拿到、重复、回退、开关分得清")
    check(!((try? String(contentsOf: log.export(settings: [:])!, encoding: .utf8)) ?? "aweme").contains("aweme"), "诊断里没有作品编号和网址")

    // —— 接上推荐列表 ——
    for (name, source) in [("本地推荐", "local"), ("网页推荐", "web")] {
        reset(); std.set(source, forKey: DYFeedSource.key); std.set(false, forKey: DYLocalFeed.portraitKey); std.set(false, forKey: DYLocalFeed.landscapeKey)
        let plan = DYLocalFeed(directory: tmp.appendingPathComponent("taste"), account: { "p" + source }), bridge = DouyinBridge(), feed = DYFeedModel(defaults: UserDefaults(suiteName: "phone-feed-\(source)")!)
        DYFeedModel.planner = plan; DYFeedModel.trial = x; feed.portraitMix = false
        var w = 0; bridge.page = { (0..<10).map { _ in w += 1; return v("w\(w)", ["类\(w % 9)", "小\(w % 9)"]) } }
        d.set(false, forKey: P.key); x.turnedOff()
        await feed.loadMore(bridge); check(asked == 0 && feed.items.allSatisfy { !$0.isTrial }, "\(name)：关着时列表里没有手机端内容，也没请求")
        d.set(true, forKey: P.key); x.turnedOn()
        next = { asked <= 2 ? fresh() : (200, body([raw(n), raw(n - 1)])) }
        await x.prepare(); await calm(x); let head = feed.items.prefix(2).map(\.id)
        feed.startTrial(after: 0)
        check(feed.items.prefix(2).map(\.id) == head && feed.items.dropFirst(2).prefix(3).allSatisfy(\.isTrial), "\(name)：打开后正看的和下一条不动，后面先放手机端的")
        for i in 0..<30 { if feed.items.count - i < 4 { await feed.loadMore(bridge); await calm(x) } }
        let phone = feed.items.filter(\.isTrial)
        check(phone.count == 10 && Set(feed.items.map(\.id)).count == feed.items.count && feed.items.last?.isTrial == false, "\(name)：手机端的放完（\(phone.count) 条），自己接上平时的推荐，没有重复")
        check(asked == 4, "\(name)：之后没有再反复拉（一共 \(asked) 次）")
        let taste = plan.taste
        for a in phone { plan.act(a, .like); plan.watched(a, played: 30, finished: true, feed: true); plan.dislike(a, [], played: 1) }
        check(plan.taste == taste && !plan.unwanted(phone[0]), "\(name)：看、赞、不感兴趣都不动本地喜好")
        let rows = await plan.statRows()
        check(rows.count == phone.count && rows.allSatisfy { $0.e == "phone" && $0.o == "phone" && $0.ks?.w == .phone && $0.r == nil }, "\(name)：统计里单独记成手机端")
        check(DYFeedSummary.compared(rows).on.isEmpty && DYFeedSummary.compared(rows).off.isEmpty, "\(name)：不混进本地推荐的对比")
        // 关掉
        let at = feed.items.firstIndex(where: \.isTrial)!, here = feed.items[at].id
        d.set(false, forKey: P.key); x.turnedOff(); feed.dropTrial(after: at)
        check(feed.items[at].id == here && feed.items.dropFirst(at + 1).allSatisfy { !$0.isTrial } && feed.items.count > at + 1, "\(name)：关掉后没看的手机端内容马上拿走，正看的不动，后面还有得划")
        let end = asked; for _ in 0..<5 { await feed.loadMore(bridge) }; check(asked == end, "\(name)：关掉后不再请求")
        plan.clearStats()
    }
    // 失败时照常有东西看
    reset(); d.set(true, forKey: P.key); x.turnedOn(); next = { (500, Data()) }; DYFeedModel.trial = x
    let feed = DYFeedModel(defaults: UserDefaults(suiteName: "phone-feed-x")!), bridge = DouyinBridge(); var w = 0; bridge.page = { (0..<10).map { _ in w += 1; return v("z\(w)") } }
    await feed.loadMore(bridge); check(asked == 1 && !feed.items.isEmpty && feed.items.allSatisfy { !$0.isTrial }, "手机端失败：推荐照常出来")
    check(DYPhoneClient.asked == 0, "测试没走真接口")
    for k in [DYFeedSource.key, DYLocalFeed.portraitKey, DYLocalFeed.landscapeKey] { std.removeObject(forKey: k) }
} }
'''
swiftc = shutil.which("swiftc") or "D:/tool/Swift/bin/swiftc.exe"
with tempfile.TemporaryDirectory(ignore_cleanup_errors=True) as t:
    t = pathlib.Path(t); (t / "T.swift").write_text(STUBS + box["MODEL"] + MAIN, encoding="utf-8")
    names = ("DYTaste.swift", "DYFeedStats.swift", "DYDislikeReason.swift", "DYFeedAsk.swift", "DYPicture.swift", "DYInterestMap.swift", "DYLocalFeed.swift", "DYShortMix.swift", "DYHashtag.swift", "DYHashtagFilter.swift", "DYPhoneTrial.swift", "DYCheckLog.swift")
    b = subprocess.run([swiftc, "-swift-version", "5", "-parse-as-library", "-o", str(t / "phonetrial.exe")] + [str(R / n) for n in names] + [str(t / "T.swift")], capture_output=True, text=True, encoding="utf-8", errors="replace")
    if b.returncode: print("FAIL 编译", "\n".join(l for l in (b.stdout + b.stderr).splitlines() if "error:" in l)[-4000:]); sys.exit(1)
    r = subprocess.run([str(t / "phonetrial.exe"), str(t)] + sys.argv[1:2], capture_output=True, text=True, encoding="utf-8", errors="replace", timeout=100); print(r.stdout, end=""); bad = r.returncode != 0
    if bad: print(r.stderr[-1500:])
def has(ok, m):
    global bad
    print(("PASS " if ok else "FAIL ") + m); bad |= not ok
c, tr, s, h, life, f, st = (read(n) for n in ("DYPhoneClient.swift", "DYPhoneTrial.swift", "DYSettingsScreen.swift", "DYRecommendFeedHost.swift", "DYFeedLifecycle.swift", "DouyinFeedView.swift", "DYFeedStatsScreen.swift"))
has(all(w not in c for w in ("sessionid", "HTTPCookieStorage.shared", "WKWebsiteDataStore", "device_id", "X-Argus", "X-Gorgon", "Mozilla", "com.ss.iphone", "DouyinBridge", "DYSession")), "请求里没有登录信息、设备编号，也不冒充官方")
has("URLSessionConfiguration.ephemeral" in c and "httpCookieStorage = nil" in c and "httpShouldHandleCookies = false" in c and "third-party client" in c and "/aweme/v1/feed/?count=6" in c, "单独的会话，不存 Cookie，如实写是第三方")
has("DouyinBridge" not in tr and "Cookie" not in tr.replace("不存 Cookie", ""), "实验这边碰不到网页登录")
has('title = "手机端推荐（匿名实验）"' in tr and "private var phoneTrial = false" in s and 'accessibilityIdentifier("settings.phoneTrial")' in s and "不带登录，不是你账号的推荐" in s, "设置里有入口，默认关，写明来源")
has("host.phoneTrialChanged(on)" in life and "DYPhoneTrial.notice(" in life, "开关马上生效，停下时提示")
has("DYFeedModel.trial = DYPhoneTrial.shared" in read("DouDuoApp.swift") and "手机端匿名内容" in read("DYWorkMetadataText.swift") and "DYPhoneTrial.title" in st, "真的接进 App；视频下面有标记，统计里单独一栏")
i = h.index("guard !item.isTrial else { return }"); has("reportWatch(item" in h[i:i + 700], "不把看手机端内容报给抖音账号")
has(f.count("Self.trial?.prepare()") == 1 and "DYPhoneClient.shared.page()" in tr and sum("DYPhoneClient.shared" in p.read_text(encoding="utf-8") for p in R.glob("*.swift")) == 1, "只有这一条路会发请求")
sys.exit(bad)
