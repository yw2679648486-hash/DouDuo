#!/usr/bin/env python3
"""抖音lite 界面改动：右侧按钮设置（编译真实 DYRailStyle 跑一遍）、悬浮上下栏、我的页入口、暂停记忆、观看记录同步的接线。

不联网、不开模拟器。
"""
from pathlib import Path
import re
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
D = ROOT / "DouDuo"
read = lambda n: (D / n).read_text(encoding="utf-8")
FEED, DOCK, RAIL, EXTRAS = read("DouyinFeedView.swift"), read("DYNavigationDock.swift"), read("DYRailStyle.swift"), read("DouyinExtras.swift")
SETTINGS, PLAYER, GALLERY = read("DYSettingsScreen.swift"), read("ShortVideoPlayer.swift"), read("DYGalleryMusic.swift")
HOST, SYNC, ACCOUNTS = read("DYRecommendFeedHost.swift"), read("DYWatchSync.swift"), read("DYAccounts.swift")
CLASSIC_SCREEN = FEED[FEED.index("struct DYClassicFeedScreen:"):FEED.index("struct DYUpstreamVideoPage:")]
CLASSIC_PAGE = FEED[FEED.index("struct DYClassicVideoPage:"):]

HARNESS = r"""
var s = DYRailStyle()
precondition(DYRailStyle.Button.allCases.allSatisfy { s.shows($0) } && s.opacity == 1 && s.showsCounts, "默认全部显示")
s.setShown(false, for: .share)
s.setOpacity(0.55)
s.showsCounts = false
let back = DYRailStyle(rawValue: s.rawValue)!
precondition(back == s && !back.shows(.share) && back.shows(.like) && !back.showsCounts && abs(back.opacity - 0.55) < 0.001, "存取一致")
precondition(s.summary.contains("分享") && !DYRailStyle().summary.contains("已屏蔽"))
s.setOpacity(0); precondition(s.opacity == DYRailStyle.opacityRange.lowerBound, "调不到完全看不见")
s.setOpacity(.nan); precondition(s.opacity == DYRailStyle.opacityRange.lowerBound)
s.setShown(true, for: .share); precondition(s.shows(.share))
let old = DYRailStyle(rawValue: "author:1:100,like:0:60,comments:1:80,collect:1:80,share:1:80,counts:0")!
precondition(abs(old.opacity - 0.8) < 0.001 && !old.shows(.like) && !old.showsCounts, "旧的每颗单独存：屏蔽照旧，不透明度取平均")
let junk = DYRailStyle(rawValue: "nope:0:10,like:0,,collect:1:abc,opacity:x")!
precondition(!junk.shows(.like) && junk.shows(.collect) && junk.opacity == 1 && junk.showsCounts, "坏值不影响其他按钮")
print("rail style passed")
"""


def run_swift(source):
    """编译并运行一小段真实代码，最后一行要打印 ok"""
    with tempfile.TemporaryDirectory(prefix="douyin-lite-") as tmp:
        path, exe = Path(tmp) / "main.swift", Path(tmp) / "t.exe"
        path.write_text(source, encoding="utf-8")
        subprocess.run(["swiftc", str(path), "-o", str(exe)], check=True)
        out = subprocess.run([str(exe)], check=True, capture_output=True, text=True).stdout
    assert out.strip().endswith("ok"), out


class LiteUI(unittest.TestCase):
    def test_rail_style_round_trip(self):
        model = RAIL[RAIL.index("struct DYRailStyle:"):RAIL.index("/// 设置 → 右侧按钮\n")]
        with tempfile.TemporaryDirectory(prefix="douyin-lite-") as tmp:
            path = Path(tmp) / "main.swift"
            path.write_text("import Foundation\n" + model + HARNESS, encoding="utf-8")
            exe = Path(tmp) / "rail.exe"
            subprocess.run(["swiftc", str(path), "-o", str(exe)], check=True)
            out = subprocess.run([str(exe)], check=True, capture_output=True, text=True).stdout
        self.assertIn("rail style passed", out)

    def test_rail_has_no_glass_and_obeys_settings(self):
        rail = CLASSIC_PAGE[CLASSIC_PAGE.index("private func actionRail("):][:500]
        self.assertNotIn("ddMediaGlass", rail)
        self.assertNotIn("actionCapsule", FEED)
        self.assertIn("allCases.filter { railStyle.shows($0) }", CLASSIC_PAGE)
        self.assertIn(".opacity(railStyle.opacity)", CLASSIC_PAGE)
        self.assertEqual(RAIL.count("Slider("), 1, "只留一个统一的不透明度")
        self.assertIn("DYRailStyleScreen()", SETTINGS)
        self.assertNotIn("capsuleLeft", CLASSIC_PAGE)

    def test_floating_bars(self):
        bar = DOCK[DOCK.index("struct DYClassicBottomBar: View"):DOCK.index("struct DYActiveVideoActionsKey")]
        order = [bar.index(k) for k in ('item("首页"', 'label("更多"', "immersiveButton\n                    item(", 'item("消息"', 'item("我"')]
        self.assertEqual(order, sorted(order), "首页 更多 隐藏界面 消息 我")
        self.assertIn(".modifier(DYBarGlass(shape: .capsule))", bar)
        self.assertIn("content.glassEffect(.regular.interactive(), in: shape)", DOCK)
        self.assertEqual(CLASSIC_SCREEN.count("DYBarGlass(shape:"), 2, "上栏和搜索键跟着一起变")
        self.assertIn("$barOpacity, in: DYFloatingBar.opacityRange", SETTINGS)
        self.assertNotIn(".fill(.bar)", bar)
        # 滑块先动、页面后换：图层动画立刻提交，不等整页排完
        pick = bar[bar.index("private func select("):][:900]
        self.assertLess(pick.index("pill.slide(to:"), pick.index("asyncAfter"))
        self.assertLess(pick.index("asyncAfter"), pick.index("else { onSelect(target) }"))
        self.assertIn("CATransaction.flush()", read("DYSlidingPill.swift"))
        self.assertNotIn("matchedGeometryEffect", bar)
        self.assertIn("if target == .home, mainTab == .home { tapChannel(tab) } else { mainTab = target }", FEED, "在首页再点首页 = 刷新")
        self.assertIn('Image(systemName: "arrow.clockwise")', bar)
        self.assertIn("holdsArrow || (tappedRefresh && refreshing)", bar, "没刷完就接着转")
        self.assertIn("refreshable: tab != .live", FEED)
        top = CLASSIC_SCREEN[CLASSIC_SCREEN.index("private var topBar: some View"):][:2600]
        self.assertIn("ForEach(DYClassicChannelDrag.order", top)
        self.assertLess(top.index("DYBarGlass("), top.index("headerSearch"), "搜索单独在玻璃胶囊右侧")
        self.assertIn("shape: .circle)", CLASSIC_SCREEN[CLASSIC_SCREEN.index("private var headerSearch"):][:900])
        self.assertIn("? 0 : DYFloatingBar.top)", CLASSIC_SCREEN)

    def test_mine_toolbar_is_settings(self):
        mine = EXTRAS[EXTRAS.index("struct DYMineScreen: View"):EXTRAS.index("private func accountChanged")]
        self.assertIn('Button("设置", systemImage: "gearshape", action: openSettings)', mine)
        self.assertNotIn("person.2.circle", mine)
        self.assertIn("onAccounts: { showAccounts = true }", EXTRAS)

    def test_pause_memory_is_optional(self):
        self.assertIn("UserDefaults.standard.bool(forKey: key)", PLAYER[PLAYER.index("enum DYPauseMemory"):][:300], "默认关")
        self.assertIn("let forgetsPause = active && userPaused && !DYPauseMemory.on", PLAYER)
        self.assertIn("!DYPauseMemory.on", GALLERY)
        self.assertIn('Toggle("记住暂停状态", isOn: $remembersPause)', SETTINGS)

    def test_watch_sync(self):
        follow = EXTRAS[EXTRAS.index("struct DYFollowFeed: View"):]
        player = EXTRAS[EXTRAS.index("struct DYListPlayer: View"):EXTRAS.index("struct DYFollowFeed: View")]
        for body in (follow, player):
            self.assertIn("watch.play(", body)
            self.assertIn("watch.stop()", body)
        # 离线视频不上报
        off = player[player.index("if offlineLibrary {\n                let id = playback.items[i].id"):]
        self.assertLess(off.index("return"), off.index("watch.play("))
        self.assertIn("await DYWatchHistorySync.pullIfNeeded(bridge)", HOST)
        self.assertIn("DYAccountStore.shared.currentID == uid else { return }", SYNC, "拉到一半换号就作废")

    def test_account_switch_drops_old_content(self):
        body = HOST[HOST.index("func reloadRecommendationsAfterLogin()"):][:1700]
        self.assertLess(body.index("feed.offlineEpoch += 1"), body.index("feed.reset()"))
        self.assertLess(body.index("where feed.loading"), body.index("await feed.loadMore(bridge)"))
        self.assertIn("bridge.restartFeedPaging()", body)
        self.assertEqual(ACCOUNTS.count("DYVideoCache.shared.retirePending()"), 2)

    def test_launch_autonext(self):
        seen = (ROOT / "DouDuo/DYSeenHistory.swift").read_text()
        body = seen[seen.index("enum DYLaunchAutoNext"):][:420]
        self.assertIn("if d.bool(forKey: key) { d.set(true, forKey: autoNextKey) }", body)
        self.assertIn('static let autoNextKey = "douyin_autoplay_v1"', body)
        self.assertIn("DYLaunchAutoNext.apply()", (ROOT / "DouDuo/DouDuoApp.swift").read_text())
        self.assertIn('Toggle("打开时自动连播", isOn: $launchAutoNext)', SETTINGS)

    def test_mobile_feed(self):
        src = read("DYMobileFeed.swift")
        self.assertIn("?? .web", src, "默认网页版")
        self.assertEqual(re.findall(r"case (web|mobile\b.*)", src[:src.index("static let key")]), ["web", 'mobile = "mobileAccount"'], "没有不带账号的选项")
        fetch = FEED[FEED.index("func fetchFeed()"):][:420]
        self.assertLess(fetch.index("fetchMobileFeed(refresh: refresh)"), fetch.index("refreshIndex += 1"), "手机端拿不到就接着走网页版")
        # 没确认认出账号就不用：那时给的是谁都一样的大众内容
        self.assertLess(src.index("guard state == true else { fail(.unconfirmed); return nil }"), src.index("return String(decoding: data, as: UTF8.self)"))
        self.assertIn("checked = state != nil", src)
        # 登录信息：没登录不请求、只带白名单里的几项、不跟跳转、不进日志、开启前先问
        self.assertIn("guard !cookie.isEmpty else { DYMobileFeedStatus.shared.text = Problem.noLogin.text; return nil }", src)
        self.assertIn("completionHandler(nil)", src)
        self.assertIn("if next == .mobile { confirmsAccount = true }", src)
        for line in src.splitlines():
            if "log(" in line:
                self.assertNotIn("cookie", line)
                self.assertNotIn("account)", line)
        self.assertIn(".onChange(of: feedSource) { _, _ in host.feedSourceChanged() }", read("DYFeedLifecycle.swift"))
        # 安卓参数和标识要成对，否则只给热门池或空
        part = src[src.index("    nonisolated static let device:"):src.index("    private static func checkAccount")].replace("nonisolated ", "")
        head = src[src.index("    nonisolated static let host"):src.index("    enum Problem")].replace("nonisolated ", "")
        run_swift("import Foundation\n#if canImport(FoundationNetworking)\nimport FoundationNetworking\n#endif\nenum M {\n" + head + part + "}\n" + r"""
let box = UserDefaults.standard; box.removeObject(forKey: M.deviceKey)
precondition(M.deviceID(webid: "7123456789012345678", box) == "7123456789012345678", "有网页版编号就用它")
precondition(M.deviceID(webid: "7999999999999999999", box) == "7123456789012345678", "定了不再变")
box.removeObject(forKey: M.deviceKey)
let made = M.deviceID(webid: "abc", box)
precondition(made.count == 19 && M.deviceID(webid: nil, box) == made, "没有就自己定一个并记住")
box.removeObject(forKey: M.deviceKey)
let r = M.feedRequest(cookie: "sessionid=a", device: made, first: true)
let q = URLComponents(url: r.url!, resolvingAgainstBaseURL: false)!.queryItems!
func v(_ n: String) -> String? { q.first { $0.name == n }?.value }
precondition(r.url!.absoluteString.hasPrefix("https://" + M.host + "/aweme/v1/feed/?"))
precondition(v("device_platform") == "android" && v("ac") == "wifi" && v("device_type") != nil && v("resolution") != nil)
precondition(r.value(forHTTPHeaderField: "User-Agent")!.hasPrefix("com.ss.android.ugc.aweme/" + v("version_code")!))
precondition(Set(q.map(\.name)).count == q.count && v("pull_type") == "0" && v("device_id") == made)
func pull(_ refresh: Bool) -> Bool { M.feedRequest(cookie: "", device: "1", first: false, refresh: refresh).url!.absoluteString.contains(refresh ? "pull_type=1&" : "pull_type=2&") }
precondition(pull(true) && pull(false), "主动刷新 1，接着刷 2")
precondition(r.value(forHTTPHeaderField: "Cookie") == "sessionid=a")
precondition(M.accountCookie(["sessionid": "x", "msToken": "secret", "sid_tt": "", "uid_tt": "u"]) == "sessionid=x; uid_tt=u")
func b(_ s: String) -> Bool? { M.recognizes(Data(s.utf8)) }
precondition(b("{\"status_code\":8,\"user\":null}") == false)
precondition(b("{\"status_code\":0,\"user\":{\"uid\":\"1\"}}") == true)
func s(_ t: String) -> Bool? { M.recognizesSession(Data(t.utf8)) }
precondition(s("{\"data\":{\"user_id\":12345678901},\"message\":\"success\"}") == true)
precondition(s("{\"data\":{\"error_code\":13,\"user_id\":0},\"message\":\"error\"}") == false)
precondition(s("{\"data\":{\"error_code\":7}}") == nil && s("") == nil)
precondition(M.knowsAccount(Data("{\"user_digged\":1}".utf8)) && !M.knowsAccount(Data("{\"user_digged\":0,\"follow_status\":0}".utf8)))
precondition(b("{\"status_code\":0,\"user\":null}") == nil && b("") == nil && b("<html>") == nil && b("{\"status_code\":2154}") == nil)
print("ok")
""")

    def test_video_codec(self):
        plan = read("DYStreamPlan.swift")
        pick = plan[plan.index("    static func pickResolution("):plan.index("    static func topUp(")]
        run_swift("import Foundation\nenum DYStreamPlan {\n" + pick + "}\n" + read("DYVideoCodec.swift") + r"""
let g: [DYVideoCodec.Gear] = [(1080, "a1080", nil, "a1080"), (720, "a720", "c720", "a720"), (540, "c540", "c540", "h540")]
typealias C = DYVideoCodec
precondition(C.auto.choose(g, target: nil) == nil, "都是自动：用默认地址")
precondition(C.auto.choose(g, target: 720)! == (720, "a720", ""))
precondition(C.avc.choose(g, target: nil)! == (720, "c720", "-avc"), "H.264 里最清晰的")
precondition(C.avc.choose(g, target: 1080)! == (720, "c720", "-avc") && C.avc.choose(g, target: 540)! == (540, "c540", ""))
precondition(C.hevc.choose(g, target: nil)! == (1080, "a1080", "") && C.hevc.choose(g, target: 540)! == (540, "h540", "-hevc"))
let only: [DYVideoCodec.Gear] = [(1080, "x", nil, "x"), (720, "y", nil, "y")]
precondition(C.avc.choose(only, target: nil) == nil && C.avc.choose(only, target: 720)! == (720, "y", ""), "没有这种格式就照自动来")
precondition(C.avc.choose([(720, "old", nil, nil)], target: 720)! == (720, "old", "") && C.hevc.choose([], target: 720) == nil, "旧缓存没有分格式")
print("ok")
""")
        self.assertIn("DYDecodeInfo.note(p)", PLAYER)
        self.assertIn('Picker("解码格式", selection: $codec)', SETTINGS)

    def test_danmaku_settings_and_block(self):
        run_swift(read("DYDanmakuBlock.swift") + r"""
var b = DYDanmakuBlock()
precondition(!b.blocks(key: DYDanmakuBlock.key("随便")), "没有词就都不屏蔽")
precondition(b.add(" 前方高能 ") == .added && b.add("前方 高能") == .duplicate && b.add("  ") == .invalid && b.add("ABC") == .added)
precondition(b.add(String(repeating: "长", count: 31)) == .invalid)
precondition(b.blocks(key: DYDanmakuBlock.key("注意！前 方高能啦")) && b.blocks(key: DYDanmakuBlock.key("ａｂｃ走起")))
precondition(!b.blocks(key: DYDanmakuBlock.key("高能")))
let back = DYDanmakuBlock(rawValue: b.rawValue)!
precondition(back == b && back.words == ["前方高能", "ABC"], "存取一致")
b.remove("abc"); precondition(b.words == ["前方高能"] && !b.blocks(key: "abc"))
precondition(DYDanmakuBlock(rawValue: "")!.words.isEmpty)
print("ok")
""")
        page, engine = read("DYDanmakuSettings.swift"), read("DYDanmakuEngine.swift")
        for token in ("DYDanmakuStyle.opacityKey", "DYDanmakuStyle.fontSizeKey", "DYDanmakuPolicy.densityKey", "DYDanmakuBlock.storageKey", 'Text("弹幕屏蔽")'):
            self.assertIn(token, page)
        self.assertIn("DYDanmakuSettingsScreen()", SETTINGS)
        entry = FEED[FEED.index("struct DYDanmakuEntryButton: View"):][:1400]
        self.assertIn(".onLongPressGesture(minimumDuration: 0.4) { settingsOpen = true }", entry)
        self.assertIn("DYDanmakuSettingsSheet()", entry)
        self.assertIn("if blocked.blocks(key: key) { done.insert(d.id); continue }", engine)
        for user in (EXTRAS, read("DYTouchpad.swift")):
            self.assertIn("opacity: CGFloat(opacitySetting), blocked: block)", user)

    def test_danmaku_bar_sits_on_keyboard(self):
        dock = read("DYKeyboardDock.swift")
        fn = dock[dock.index("    nonisolated static func lift("):dock.index("    func body(content:")].replace("nonisolated ", "")
        run_swift("import Foundation\nenum K { static let gap: CGFloat = 8\n" + fn + "}\n" + r"""
precondition(K.lift(areaBottom: 926, keyboardTop: nil, rest: 80) == 80)
precondition(K.lift(areaBottom: 926, keyboardTop: 529, rest: 80) == 405, "外层没让位：自己让")
precondition(K.lift(areaBottom: 529, keyboardTop: 529, rest: 80) == 8, "外层让过了：只留 8")
precondition(K.lift(areaBottom: 500, keyboardTop: 529, rest: 80) == 8)
print("ok")
""")
        self.assertEqual(FEED.count(".modifier(DYKeyboardDock(rest:"), 2)

    def test_option_switches_are_obvious(self):
        panel = read("DYVideoOptionsPanel.swift")
        self.assertEqual(panel.count("Self.fill(on:"), 2)
        self.assertNotIn(".black.opacity(selected", panel)


if __name__ == "__main__":
    unittest.main()
