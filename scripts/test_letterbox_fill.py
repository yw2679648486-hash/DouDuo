#!/usr/bin/env python3
"""视频背景：封面模糊 / 封面模糊（暗）/ 深灰 / 纯黑；封面只处理一次、不取帧，实时环境光已删。"""
import pathlib, sys
ROOT = pathlib.Path(__file__).resolve().parent.parent
R = ROOT / "DouDuo"
f = (R / "DYLetterboxFill.swift").read_text()
sv = (R / "ShortVideoPlayer.swift").read_text()
lp = (R / "DYFeedLivePage.swift").read_text()
lr = (R / "DouyinLiveRoom.swift").read_text()
fv = (R / "DouyinFeedView.swift").read_text()
fails = []
def check(ok, msg):
    print(("PASS " if ok else "FAIL ") + msg)
    if not ok: fails.append(msg)

check("static let defaultStyle = DYLetterboxStyle.dim" in f, "默认用压暗的封面模糊")
check("case blur, dim, gray, black" in f, "四档：封面模糊 / 暗 / 深灰 / 纯黑")
check("static let gray = Color(white: 0.11)" in f and "static let dimStrength: Double = 0.4" in f, "深灰和暗档都比原来的模糊暗")
st = (R / "DYSettingsScreen.swift").read_text()
check('Picker("视频背景", selection: $letterboxStyle)' in st, "设置里能选背景")
check("ImageCache.shared.loadThumb(url, maxPixel: 96)" in f and "NSCache<NSURL, DYCoverArt>" in f, "封面只取小图、处理一次并缓存")
check("CADisplayLink" not in f and "Timer(" not in f and "copyPixelBuffer" not in f, "不跑定时器、不取帧")
for gone in ("DYVideoAmbient.swift", "DYLiveAmbient.swift", "DYDeskLight.swift"):
    check(not (R / gone).exists(), f"逐帧环境光已删：{gone}")
allsrc = "".join(p.read_text() for p in R.glob("*.swift"))
for gone in ("DYAmbientBackdrop(", "DYLiveAmbientBackdrop(", "DYVideoAmbient.", ".dyDeskLight("):
    check(gone not in allsrc, f"没有残留引用：{gone}")
check("if letterboxStyle != .black {\n                DYLetterboxBackdrop(style: letterboxStyle, url: posterURL)" in sv, "短视频：开关开着就画，不等当前条")
check("DYLetterboxBackdrop(style: letterboxStyle, url: live.cover" in lp and "if letterboxStyle != .black {" in lp, "推荐直播：封面模糊，不截画面")
check("letterboxStyle == .black ? .black : .clear" in lr, "直播间：开填充时画面留边透明")
check("_ = await DYCoverArt.load(c)" in fv and "let art = DYLetterboxFill.style.usesCover" in fv, "预热池提前算好封面模糊图")
check("if let hit = DYCoverArt.cached(url)" in f and ".animation(" not in f, "已缓存的同步显示、不淡入")
sys.exit(1 if fails else 0)
