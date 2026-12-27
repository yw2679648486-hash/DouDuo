#!/usr/bin/env python3
"""抖音网页版 界面改动：右侧按钮设置（编译真实 DYRailStyle 跑一遍）、悬浮上下栏、我的页入口、暂停记忆、观看记录同步的接线。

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
        self.assertIn(".modifier(DYBarGlass(shape: .capsule, slots: 5, onTap: tapSlot))", bar)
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

    def test_classic_runs_on_every_supported_system(self):
        """iOS 27.0.1 曾退回旧布局：设置要退回视频页才弹出来，不透明度和屏蔽按钮也不管用"""
        self.assertIn("static let current = Self.duoClassic", FEED)
        for name, text in (("DYClassicFeedScreen", FEED), ("DYClassicVideoPage", FEED),
                           ("DYClassicBottomBar", read("DYNavigationDock.swift")), ("DYClassicBottomBarHost", read("DYNavigationDock.swift")),
                           ("DYNativeVideoActions", read("DYNavigationDock.swift")), ("DYVideoOptionsPanel", read("DYVideoOptionsPanel.swift"))):
            at = text.index(f"struct {name}:")
            self.assertNotIn("@available", text[max(0, at - 40):at], name)
        for f in sorted((ROOT / "DouDuo").glob("*.swift")):
            self.assertNotRegex(f.read_text(encoding="utf-8"), r"#available\(iOS 27\.1, \*\), (DDChromeMode\.isClassic|usesClassicLayout|isClassicChrome|classic\b)", f.name)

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
        gate = read("DYHistoryGate.swift")
        self.assertIn("guard account() == uid, await session() == me else {", gate, "拉到一半换号就作废")
        self.assertIn("await bridge.historyPage($0)", SYNC, "要分清没成功和要验证，不走普通列表")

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

    def test_login_never_sent_to_phone_api(self):
        """登录信息只能发给网页版域名：发给手机端接口（snssdk / amemv），抖音几分钟后就作废登录"""
        self.assertFalse((ROOT / "DouDuo/DYMobileFeed.swift").exists())
        for p in sorted((ROOT / "DouDuo").rglob("*.swift")):
            s = p.read_text(encoding="utf-8")
            if re.search(r"https://[a-z0-9.-]*(snssdk|amemv)\.com", s):
                self.assertIn(p.name, ("DYPublicationRegionClient.swift", "DYPhoneClient.swift"), "只有查地区和匿名实验能连，而且不带登录")
                for login in ("DYNativeCookies", "DYCookieJar", "DYNativeTicket", "WKWebsiteDataStore", "HTTPCookieStorage", "DYLoginState", "DouyinBridge", "sessionid", "device_id", "iid="):
                    self.assertNotIn(login, s, p.name)
                self.assertNotIn('"Cookie"', s)
                self.assertIn("configuration.httpCookieStorage = nil", s)
            for gone in ("DYMobileFeed", "DYRecommendSource", "feedSourceChanged"):
                self.assertNotIn(gone, s, p.name)
        self.assertIn('["douyin_feed_source_v1", "douyin_mobile_device_v1"]', read("DYWatchSync.swift"))
        self.assertIn("DYWatchReportStatus.dropMobileFeed()", read("DouDuoApp.swift"))
        self.assertIn("if (!(await sdkReady())) return", FEED[FEED.index("private static let watchJS"):][:120], "没签名的写请求不发")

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

    def test_faded_bars_stay_tappable(self):
        dock = read("DYNavigationDock.swift")
        glass = dock[dock.index("struct DYBarGlass<"):]
        glass = glass[:glass.index("\n}\n")]
        self.assertIn(".glassEffect(.regular.interactive(), in: shape)\n            .opacity(opacity)\n            .overlay {", glass)
        self.assertIn("if opacity < 0.995 { DYBarTapLayer(", glass, "点击层要在调淡的外面")
        self.assertNotIn(".background", glass, "玻璃垫在后面时，调淡后的上下栏点不到")
        # 点击层的格子顺序要和底栏按钮的顺序一样：首页 更多 隐藏界面 消息 我
        tap = dock[dock.index("private func tapSlot("):][:420]
        order = [tap.index(k) for k in ("case 0: select(.home)", "case 1: DYMoreBubble.toggle(", "case 2: onImmersive()", "case 3: select(.messages)", "default: select(.mine)")]
        self.assertEqual(order, sorted(order))
        self.assertIn("slots: DYClassicChannelDrag.order.count) { slot, _ in\n                tapChannel(DYClassicChannelDrag.order[slot])", CLASSIC_SCREEN)
        self.assertIn("DYBarGlass(shape: .circle) { _, _ in openSearch() }", CLASSIC_SCREEN)

    def test_exit_immersive_tappable_while_playing(self):
        # 播放时退出键是透明的，点击层必须盖在「播放时隐藏」的外面，不然那块位置点了没反应（165–178）
        dock = read("DYNavigationDock.swift")
        body = dock[dock.index("if immersive {\n                immersiveButton"):]
        body = body[:body.index("} else {")]
        self.assertLess(body.index("DYHiddenWhilePlaying(enabled: true)"), body.index(".overlay { DYBarTapLayer(slots: 1) { _, _ in onImmersive() }"))

    def test_option_switches_are_obvious(self):
        panel = read("DYVideoOptionsPanel.swift")
        self.assertEqual(panel.count("Self.fill(on:"), 2)
        self.assertNotIn(".black.opacity(selected", panel)


if __name__ == "__main__":
    unittest.main()
