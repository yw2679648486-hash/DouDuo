#!/usr/bin/env python3
"""看评论时怎么连播：默认循环当前视频；选「连播并换评论」时照常切下一条，评论面板跟着重建。"""
import pathlib, re, subprocess, sys, tempfile
R = pathlib.Path(__file__).resolve().parent.parent / "DouDuo"
read = lambda n: (R / n).read_text(encoding="utf-8")
sv, f, d, h, s = (read(n) for n in ("ShortVideoPlayer.swift", "DouyinFeedView.swift", "DouyinDuoLayout.swift",
                                     "DYRecommendFeedHost.swift", "DYSettingsScreen.swift"))
life = re.search(r"final class PageLife \{.*?\n\}", sv, re.S).group(0)
MAIN = r'''
@main struct T { static func main() {
    let d = UserDefaults.standard, key = DYCommentPlayback.key
    d.removeObject(forKey: key)
    let page = PageLife(); var advanced = 0
    page.onEnded = { advanced += 1 }
    func end() -> Bool { let n = advanced; page.onEnded?(); return advanced > n }   // true = 切到下一条
    func check(_ ok: Bool, _ m: String) { print((ok ? "PASS " : "FAIL ") + m); if !ok { exit(1) } }

    check(end(), "没开评论：照常连播")
    var panel: DYCommentHold? = DYCommentHold()
    panel!.open = true
    check(!end(), "默认：开着评论循环当前视频")
    panel!.open = false
    check(end(), "关掉评论：接着连播")

    d.set("follow", forKey: key)
    panel!.open = true
    check(end() && DYCommentPlayback.isOpen, "选了连播并换评论：照常切下一条")
    panel!.busy = true
    check(!end(), "正在打字：先不换")
    panel!.busy = false
    check(end(), "打完字：继续连播")

    // 换视频：新面板先出现、旧面板后消失，状态不能串
    let next = DYCommentHold(); next.open = true
    panel!.open = false; panel!.busy = false
    check(DYCommentPlayback.isOpen, "旧面板退场不影响新面板")
    next.open = false
    check(!DYCommentPlayback.isOpen, "都关了")

    panel!.busy = true
    panel = nil
    check(end(), "面板被回收：记号自动失效，不会一直卡住连播")

    let resident = DYCommentHold(); resident.open = false
    d.set("loop", forKey: key)
    check(end(), "半折叠常驻评论不算点开")
    d.set("乱写", forKey: key)
    check(DYCommentPlayback.current == .loop, "存的值认不出时用默认")
    page.onEnded = nil
    check(page.onEnded == nil, "没开自动连播：一直循环")
    d.removeObject(forKey: key)
    print("PLAYBACK OK")
} }
'''
with tempfile.TemporaryDirectory(ignore_cleanup_errors=True) as t:
    t = pathlib.Path(t); m = t / "t.swift"; exe = t / "t.exe"
    m.write_text(read("DYCommentPlayback.swift") + "\n" + life + MAIN, encoding="utf-8")
    r = subprocess.run(["swiftc", "-swift-version", "5", "-parse-as-library", str(m), "-o", str(exe)], capture_output=True, text=True, encoding="utf-8")
    assert r.returncode == 0, r.stdout + r.stderr
    r = subprocess.run([str(exe)], capture_output=True, text=True, encoding="utf-8", timeout=30)
    print(r.stdout, end="")
    assert r.returncode == 0 and "PLAYBACK OK" in r.stdout, r.stdout + r.stderr

fails = []
def check(ok, msg):
    print(("PASS " if ok else "FAIL ") + msg)
    if not ok: fails.append(msg)
sheet = d.split("struct DYCommentSheet: View {", 1)[1].split("\n}\n", 1)[0]
check(".id(aweme.id)" in sheet, "底部弹出的评论面板随视频重建")
for name in ("DYCommentStage.swift", "DouyinDuoLayout.swift"):
    t = read(name)
    for m in re.finditer(r"DYCommentPanel\(bridge", t):
        check(re.search(r"\.id\((cur|aweme)\.id\)", t[m.start():m.start() + 700]) is not None, f"{name} 每处评论面板都随视频重建")
panel = f[f.index("struct DYCommentPanel: View {"):f.index("struct DYCommentMedia: View {")]
check("playHold.open = onClose != nil" in panel and "playHold.open = false; playHold.busy = false" in panel, "面板开关都登记")
check("DYCommentPlayback.isOpen ? rest.first { $0.live == nil } : rest.first" in h and h.count("nextAutoItem(after: ") == 2, "开着评论时跳过直播间")
check('Picker("看评论时", selection: $commentPlayback)' in s, "设置里能选")
sys.exit(1 if fails else 0)
