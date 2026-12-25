#!/usr/bin/env python3
"""评论区背景：六档底色，文字深浅跟着底色走；选了固定底色时不叠玻璃。"""
import pathlib, re, sys
R = pathlib.Path(__file__).resolve().parent.parent / "DouDuo"
read = lambda n: (R / n).read_text(encoding="utf-8")
t, f, d, s = read("DYCommentTone.swift"), read("DouyinFeedView.swift"), read("DouyinDuoLayout.swift"), read("DYSettingsScreen.swift")
panel = f[f.index("struct DYCommentPanel: View {"):f.index("struct DYCommentMedia: View {")]
fails = []
def check(ok, msg):
    print(("PASS " if ok else "FAIL ") + msg)
    if not ok: fails.append(msg)

check("case glass, blur, dim, gray, black, white" in t and "defaultTone = DYCommentTone.glass" in t, "六档，默认仍是毛玻璃")
check("case .white: .light" in t and "case .blur, .dim, .gray, .black: .dark" in t, "白底用深色字，其余用浅色字")
strength = {k: float(v) for k, v in re.findall(r"static let (\w+)Strength: Double = ([\d.]+)", t)}
check(strength["dim"] < strength["blur"] < 1, "两档封面都比视频背景暗，且暗档更暗")
check('Picker("评论区背景", selection: $commentTone)' in s, "设置里能选")
check("tone.scheme ?? appScheme" in panel and ".environment(\\.colorScheme, scheme)" in panel, "面板内文字深浅跟底色")
check(panel.count("fillsPane && tone == .glass") == 2 and "if tone != .glass { backdrop }" in panel, "侧栏和输入条都换底")
check(".contextMenu {" not in panel and "dyCommentMenu(tone: tone" in panel, "长按菜单的预览也跟底色")
check("glass: tone == .glass" in d and "kind != .comments || commentTone == .glass" in d, "只有评论面板受影响，分享和选项面板仍是玻璃")
check("DYLetterboxFill.style.usesCover || DYCommentTone.current.usesCover" in f, "预热时一起算好封面")
sys.exit(1 if fails else 0)
