#!/usr/bin/env python3
"""启动时固定用经典界面；视频背景只迁移一次；低系统回退界面里直板机横屏收起概念导航胶囊。"""
import pathlib, sys
R = pathlib.Path(__file__).resolve().parent.parent / "DouDuo"
feed = (R / "DouyinFeedView.swift").read_text()
app = (R / "DouDuoApp.swift").read_text()
fails = []
def check(ok, msg):
    print(("PASS " if ok else "FAIL ") + msg)
    if not ok: fails.append(msg)

nd = feed[feed.index("enum DDNewDefaults {"):]
nd = nd[:nd.index("\n}\n") + 3]
check("guard d.object(forKey: DYLetterboxFill.key) == nil else { return }" in nd, "只写一次，之后用户改了不再动")
check("DDChromeMode" not in nd, "默认值里不再改界面模式")
check("wasOff ? DYLetterboxStyle.black : DYLetterboxFill.defaultStyle" in nd, "以前关掉的保留纯黑，其余用默认背景")
mode = feed[feed.index("enum DDChromeMode:"):feed.index("enum DDNewDefaults {")]
check("if #available(iOS 27.1, *) { return .duoClassic }" in mode, "能用经典就用经典")
check("defaults.set(current.rawValue, forKey: key)" in mode, "每次启动都写回经典，存着的旧模式失效")
check("defaults.removeObject(forKey: DYConceptMetrics.capsuleLeftKey)" in mode, "清掉已删除的胶囊靠左")
check("availableCases" not in feed, "没有可选模式列表")
check(app.index("DDNewDefaults.apply()") > app.index("DDChromeMode.enforceClassic()"), "启动时在读取模式前固定经典")
dock = feed[feed.index("    private var hidesConceptNavForLandscape: Bool {"):feed.index("    /// 概念简洁：信息 / 我的页右下角也是这根导航胶囊")]
check("return hingeClosed && (vSize == .compact || feedHost.width > feedHost.height)" in dock and "return vSize == .compact" in dock, "直板机横屏、Duo 外屏横放都收起导航胶囊")
_land = dock[dock.index("if hidesConceptNavForLandscape {"):dock.index("} else if #available(iOS 27.1, *) {", dock.index("if hidesConceptNavForLandscape {"))]
check("DYConceptNavCapsule" not in _land and "DYOrientationLock.landscape.rawValue" in _land, "横屏时不画黑色导航胶囊（只在锁横屏时留一颗解锁按钮）")
rail = feed[feed.index("    private func conceptTopRail("):feed.index("    private var hidesConceptNavForLandscape: Bool {")]
check("let navHidden = hidesConceptNavForLandscape" in rail and "DYConceptRailLayout.fitting(h - 24" in rail, "胶囊收起时按钮列按整屏高度取尺寸")
check("navHidden ? max(12, (h - layout.height) / 2)" in rail, "胶囊收起时按钮列上下居中")
chrome = (R / "DYConceptChrome.swift").read_text()
settings = (R / "DYSettingsScreen.swift").read_text()
live = (R / "DYFeedLivePage.swift").read_text()
cap = (R / "DYRailCapsule.swift").read_text()
for gone in ("界面模式", "胶囊靠左", "按钮胶囊", "导航胶囊颜色"):
    check(gone not in settings, f"设置里没有「{gone}」")
check("if glass { content.ddMediaGlassCapsule() } else { content.themeShadow(.mediaLabel) }" in chrome, "关掉只留图标（带阴影）")
col = feed[feed.index("    private func conceptColumn("):]
col = col[:col.index(".modifier(DYHoldBoostArea")]
check(".ddConceptRailBackground()" in col and ".ddMediaGlassCapsule()" not in col, "视频按钮列跟开关走")
check(".ddConceptRailBackground()" in live, "直播频道按钮列跟开关走")
check("DYRailCapsule(slots: liveChannelSlots, concept: true)" in feed and "if concept { content.ddConceptRailBackground() } else { content }" in cap, "直播列表按钮列跟开关走，其它界面没有玻璃底")
duo = (R / "DouyinDuoLayout.swift").read_text()
check("let centered = DDChromeMode.isConceptRail(chromeModeRaw)" in duo and "raisesFit && !centered ?" in duo, "概念模式完整画面上下居中，跟按钮列对齐")
sys.exit(1 if fails else 0)
