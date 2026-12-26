#!/usr/bin/env python3
"""观看信号：看完 / 点赞 / 看满 30 秒、1 分钟 跟着下一次推荐请求带给抖音；推荐不提前拉太多。"""
import pathlib, re, shutil, subprocess, sys, tempfile
R = pathlib.Path(__file__).resolve().parent.parent / "DouDuo"
read = lambda n: (R / n).read_text(encoding="utf-8")
MAIN = r'''
@main struct T { @MainActor static func main() {
    func check(_ ok: Bool, _ m: String) { print((ok ? "PASS " : "FAIL ") + m); if !ok { exit(1) } }
    let s = DYWatchSignals()
    func watch(_ id: String, from: Double = 0, _ seconds: Double) {
        var t = from; s.tick(id, t)
        while t < from + seconds { t += 0.25; s.tick(id, t) }
    }
    s.enter("a", author: "ua"); watch("a", 20)
    check(s.leave("a") == .init(finished: false, position: 20, played: 20) && s.prefer.count == 0, "只看了 20 秒：不算")
    s.enter("n1", author: "u"); watch("n1", 5); s.finish("n1"); s.autoNext("n1")
    s.enter("n2", author: "u"); watch("n2", 5); s.autoNext("n2", now: Date().addingTimeInterval(-10))
    s.enter("n3", author: "u"); watch("n3", 5); s.finish("n3")
    check(s.leave("n1")!.auto && !s.leave("n2")!.auto && !s.leave("n3")!.auto, "播完自动切走的认得出；没切成、后来自己划的算手动")
    s.reset()
    s.enter("b", author: "ub"); watch("b", 31)
    _ = s.leave("b")
    check(s.prefer.halfMin == ["b", "ub"] && s.prefer.min.isEmpty, "看满 30 秒")
    s.enter("c", author: "uc"); watch("c", 25); s.finish("c"); s.tick("c", 0); watch("c", 25); s.finish("c"); s.tick("c", 0); watch("c", 12)
    check(s.prefer.fsn == ["c", "uc"], "放到结尾马上记，循环几遍只记一次")
    let c = s.leave("c")
    check(c?.finished == true && c?.position == 12, "循环后划走也算看完")
    check(s.prefer.halfMin == ["b", "ub", "c", "uc"] && s.prefer.min == ["c", "uc"], "循环的时间累计：两遍多 = 满 1 分钟")
    s.enter("d", author: "ud"); s.tick("d", 100); watch("d", from: 100, 3); s.tick("d", 400); watch("d", from: 400, 3)
    _ = s.leave("d")
    check(!s.prefer.halfMin.contains("d"), "拖进度条跳过的不算看过")
    check(s.leave("zz") == nil, "没播过的没有记录")
    s.enter("pic", author: "up"); for i in 0..<140 { s.look("pic", 0.5, page: i / 30) }
    let lp = s.leave("pic")!
    check(lp.played == 70 && lp.pages == 5 && !lp.finished && !s.prefer.min.contains("pic"), "图文：记停了多久、看了几张，不当成看满一分钟的视频告诉抖音")
    s.look("gone", 0.5, page: 0); check(s.leave("gone") == nil, "不是当前条的不记")
    s.tick("never", 5); s.finish("never")
    check(s.leave("never") == nil, "不是当前条的位置不收")
    s.enter("n", author: nil); s.finish("n"); s.like("n", author: nil)
    check(!s.prefer.fsn.contains("n") && s.prefer.like.isEmpty, "没有作者编号的不带（要成对）")
    s.like("b", author: "ub"); s.like("b", author: "ub")
    check(s.prefer.like == ["b", "ub"], "点赞只记一次")

    let old = s.take()
    check(s.prefer == .init() && old.like == ["b", "ub"], "拉推荐时取走")
    s.like("e", author: "ue"); s.like("b", author: "ub")
    s.putBack(old)
    check(s.prefer.like == ["b", "ub", "e", "ue"] && s.prefer.fsn == ["c", "uc"], "没拉到就放回来，不重复")
    for i in 0..<80 { s.like("x\(i)", author: "u") }
    check(s.prefer.like.count == DYWatchSignals.cap * 2 && s.prefer.like.suffix(2) == ["x79", "u"], "最多带 50 条，留最近的")

    let raw = old.rawData(autoPlay: true, muted: false, danmaku: true)
    let o = try! JSONSerialization.jsonObject(with: Data(raw.utf8)) as! [String: Any]
    let v = o["videoPrefer"] as! [String: [String]]
    check(Set(v.keys) == ["fsn", "like", "halfMin", "min"] && v["fsn"] == ["c", "uc"], "格式和网页版一样")
    check(raw.contains("\"is_client\":false") && o["is_auto_play"] as? Int == 1 && o["is_mute"] as? Int == 0 && o["related_recommend"] as? Int == 1, "其它字段")
    s.received(10); s.received(6)
    check(s.views == 16, "累计给过多少条")
    s.reset()
    check(s.views == 0 && s.prefer == .init(), "换账号清空")

    func p(_ t: String) -> String? { problem(Data(t.utf8)) }
    check(p("{\"stats\":[200,0],\"history\":[200,0]}") == nil && p("{\"stats\":[200,0],\"history\":[0,null]}") == nil, "上报成功")
    check(p("{\"stats\":[-10,null],\"history\":[-10,null]}") == "播放签名还没准备好", "缺凭证说清楚")
    check(p("{\"stats\":[200,null],\"history\":[200,0]}") == "播放 200/空" && problem(nil) == "没连上", "空回答算失败")
} }
'''
f, h, w, x, sv = (read(n) for n in ("DouyinFeedView.swift", "DYRecommendFeedHost.swift", "DYWatchSync.swift", "DouyinExtras.swift", "ShortVideoPlayer.swift"))
swiftc = shutil.which("swiftc") or "D:/tool/Swift/bin/swiftc.exe"
i = w.index("    nonisolated static func problem(")
fn = w[i:w.index("\n    }\n", i) + 7].replace("    nonisolated static func", "func", 1)
with tempfile.TemporaryDirectory(ignore_cleanup_errors=True) as t:
    t = pathlib.Path(t); (t / "T.swift").write_text("import Foundation\n" + fn + MAIN, encoding="utf-8")
    b = subprocess.run([swiftc, "-swift-version", "5", "-parse-as-library", "-o", str(t / "t.exe"), str(R / "DYWatchSignals.swift"), str(t / "T.swift")], capture_output=True, text=True, encoding="utf-8", errors="replace")
    if b.returncode: print("FAIL 编译", (b.stdout + b.stderr)[-3000:]); sys.exit(1)
    r = subprocess.run([str(t / "t.exe")], capture_output=True, text=True, encoding="utf-8", errors="replace"); print(r.stdout, end=""); bad = r.returncode != 0
def has(ok, m):
    global bad
    print(("PASS " if ok else "FAIL ") + m); bad |= not ok
js = f[f.index("private static let tabFeedRequestJS"):][:900]
has("aweme_pc_rec_raw_data: behavior, view_count: views" in js and "share_aweme_id: ''" in js, "推荐请求带上观看信号和已看条数")
fetch = f[f.index("func fetchFeed()"):f.index("func digg(")]
has(fetch.count("signals.putBack(prefer)") == 2, "没拉到要放回来")
has('refreshIndex <= 1 || refresh ? "0" : "2"' in fetch and "private var refreshIndex = 0" in f, "第一页和主动刷新 pull_type=0，序号从 1 开始")
has("play/progress" not in f + w, "不多发写请求：看到哪里不单独上报")
has("DYWatchSignals.shared.tick(id, time)" in x[x.index("enum DDNowPlaying"):][:900], "播放位置接上")
has(re.search(r"func noteSavedPlayback\(completed: Bool\) \{\n\s+if completed \{ DYWatchSignals.shared.finish\(id\) \}\n\s+guard", sv) and sv.count("noteSavedPlayback(completed: true)") == 3, "三种播完都算看完")
has("if liked { DYWatchSignals.shared.like(id, author: item?.isTrial == true ? nil : item?.author.uid) }" in x, "点赞接上；手机端匿名实验的不带作者，不会发给抖音")
rep = h[h.index("func reportWatch(old"):][:1200]
has(rep.index("bridge.leftVideo(") < rep.index("item.live == nil else { return }"), "划到直播间时，上一条照样结算")
has(w.count("bridge.leftVideo(previous)") == 1 and "bridge?.leftVideo(current)" in w, "关注页、列表播放器同一口径")
has("let want = 6\n" in h and "let enough = firstScreen ? 1 : plan == nil ? 3 : want\n" in f, "不提前拉太多")
sys.exit(bad)
