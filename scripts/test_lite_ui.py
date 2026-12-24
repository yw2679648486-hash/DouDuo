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
precondition(DYRailStyle.Button.allCases.allSatisfy { s.shows($0) && s.opacity($0) == 1 } && s.showsCounts, "默认全部显示")
s.setShown(false, for: .share)
s.setOpacity(0.55, for: .like)
s.setOpacity(0, for: .comments)
s.showsCounts = false
precondition(s.opacity(.comments) == DYRailStyle.opacityRange.lowerBound, "调不到完全看不见")
let back = DYRailStyle(rawValue: s.rawValue)!
precondition(back.rawValue == s.rawValue && !back.shows(.share) && back.shows(.like) && !back.showsCounts, "存取一致")
precondition(abs(back.opacity(.like) - 0.55) < 0.001 && back.opacity(.author) == 1)
precondition(s.summary.contains("分享") && !DYRailStyle().summary.contains("已屏蔽"))
s.setShown(true, for: .share)
precondition(s.shows(.share))
s.setOpacityForAll(0.7)
precondition(DYRailStyle.Button.allCases.allSatisfy { abs(s.opacity($0) - 0.7) < 0.001 })
let junk = DYRailStyle(rawValue: "nope:0:10,like:0,,collect:1:abc")!
precondition(!junk.shows(.like) && junk.shows(.collect) && junk.opacity(.collect) == 1 && junk.showsCounts, "坏值不影响其他按钮")
print("rail style passed")
"""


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
        self.assertIn(".opacity(railStyle.opacity(b))", CLASSIC_PAGE)
        self.assertIn("DYRailStyleScreen()", SETTINGS)
        self.assertNotIn("capsuleLeft", CLASSIC_PAGE)

    def test_floating_bars(self):
        bar = DOCK[DOCK.index("struct DYClassicBottomBar: View"):DOCK.index("struct DYActiveVideoActionsKey")]
        order = [bar.index(k) for k in ('item("首页"', 'label("更多"', "immersiveButton\n                    item(", 'item("消息"', 'item("我"')]
        self.assertEqual(order, sorted(order), "首页 更多 隐藏界面 消息 我")
        self.assertIn(".glassEffect(.regular.interactive(), in: .capsule)", bar)
        self.assertNotIn(".fill(.bar)", bar)
        top = CLASSIC_SCREEN[CLASSIC_SCREEN.index("private var topBar: some View"):][:2600]
        self.assertIn("ForEach(DYClassicChannelDrag.order", top)
        self.assertLess(top.index(".glassEffect("), top.index("headerSearch"), "搜索单独在玻璃胶囊右侧")
        self.assertIn("in: .circle)", CLASSIC_SCREEN[CLASSIC_SCREEN.index("private var headerSearch"):][:900])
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

    def test_mobile_feed_is_optional(self):
        src = (ROOT / "DouDuo/DYMobileFeed.swift").read_text()
        feed = (ROOT / "DouDuo/DouyinFeedView.swift").read_text()
        self.assertIn("?? .web", src, "默认网页版")
        fetch = feed[feed.index("func fetchFeed()"):][:300]
        self.assertLess(fetch.index("fetchMobileFeed()"), fetch.index("refreshIndex += 1"), "手机端拿不到就接着走网页版")
        # 登录信息：只在选了带账号时读、只带白名单里的几项、不跟跳转、不进日志
        self.assertIn("if source == .mobileAccount { cookie = accountCookie(", src)
        self.assertIn("completionHandler(nil)", src)
        self.assertIn("if next == .mobileAccount { confirmsAccount = true }", src)
        for line in src.splitlines():
            if "log(" in line:
                self.assertNotIn("cookie", line)
        life = (ROOT / "DouDuo/DYFeedLifecycle.swift").read_text()
        self.assertIn(".onChange(of: feedSource) { _, _ in host.feedSourceChanged() }", life)


if __name__ == "__main__":
    unittest.main()
