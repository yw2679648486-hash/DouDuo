#!/usr/bin/env python3
"""超分 / 插帧的规则：什么时候补、画在哪、赶不上怎么办（纯计算，不需要苹果系统）"""
import pathlib, subprocess, tempfile
ROOT = pathlib.Path(__file__).resolve().parent.parent / "DouDuo"
SRC = (ROOT / "DYVideoEnhance.swift").read_text(encoding="utf-8")
if __import__("sys").platform != "darwin": 
    SRC = SRC.replace("import CoreGraphics\n", "") + "\nextension ProcessInfo { enum ThermalState { case nominal, fair, serious, critical } }\n"
MAIN = r'''
func check(_ ok: Bool, _ what: String) { precondition(ok, what) }
func feed(_ t: inout DYFrameTimeline, fps: Double, count: Int, from: Double = 0) -> [DYFrameTimeline.Link] {
    (0..<count).map { t.arrived(from + Double($0) / fps) }
}
var t = DYFrameTimeline()
let links = feed(&t, fps: 30, count: 10)
check(links[0] == .restart && links[1] == .single, "开头几帧先摸清帧率")
if case .follows(let mid) = links[9] { check(abs(mid - (9.0 / 30 - 1.0 / 60)) < 1e-9, "补在正中间") } else { check(false, "30 帧应该补") }
check(t.canInterpolate(rate: 1) && t.canInterpolate(rate: 1.5) && !t.canInterpolate(rate: 2) && !t.canInterpolate(rate: 0), "2 倍速和暂停时不补")
check(t.arrived(10) == .restart && !t.canInterpolate(rate: 1), "跳进度后重新摸")
check(t.arrived(9.9) == .restart, "往回拖也重新来")
var fast = DYFrameTimeline(); _ = feed(&fast, fps: 60, count: 10); check(!fast.canInterpolate(rate: 1), "60 帧不用补")
var film = DYFrameTimeline(); _ = feed(&film, fps: 24, count: 10); check(film.canInterpolate(rate: 1), "24 帧要补")
var drop = DYFrameTimeline(); _ = feed(&drop, fps: 30, count: 10)
check(drop.arrived(9.0 / 30 + 2.0 / 30) == .single, "中间丢了一帧就不硬补")
var late = DYFrameTimeline(); for _ in 0..<50 { late.late(by: 0.02) }
check(late.delay == DYFrameTimeline.maxDelay, "画面最多晚 45 毫秒，声画不会对不上")
late.restart(); check(late.delay == DYFrameTimeline.maxDelay, "换视频保留学到的等待")

var ok = DYFrameScore(); for i in 0..<120 { ok.pair(); if i % 10 == 0 { ok.miss() } }; check(!ok.tooSlow() && ok.pairs == 0, "偶尔没赶上继续补")
var bad = DYFrameScore(); for i in 0..<120 { bad.pair(); if i % 2 == 0 { bad.miss() } }; check(bad.tooSlow(), "一半没赶上就停")
check(bad.totalPairs == 120 && bad.totalMissed == 60, "总数留着给设置页看")

typealias E = DYVideoEnhance
check(E.interpolationSizes(width: 1080, height: 1920).map { "\($0.width)x\($0.height)" } == ["1080x1920", "810x1440", "720x1280", "540x960"], "1080p 依次缩小")
check(E.interpolationSizes(width: 577, height: 1023).allSatisfy { $0.width % 2 == 0 && $0.height % 2 == 0 }, "宽高取偶数")
let phone = CGSize(width: 428, height: 926)
let fill = E.layout(bounds: phone, video: CGSize(width: 1080, height: 1920), fill: true)!
check(fill.frame == CGRect(origin: .zero, size: phone) && fill.crop.width < 1 && abs(fill.crop.height - 1) < 1e-9 && abs(fill.crop.midX - 0.5) < 1e-9, "铺满：左右对称裁掉")
let fit = E.layout(bounds: phone, video: CGSize(width: 1920, height: 1080), fill: false)!
check(abs(fit.frame.width - 428) < 1e-9 && abs(fit.frame.midY - 463) < 1e-9 && fit.crop == CGRect(x: 0, y: 0, width: 1, height: 1), "完整显示：居中不裁")
check(E.layout(bounds: .zero, video: phone, fill: true) == nil && E.layout(bounds: phone, video: .zero, fill: true) == nil, "尺寸没到先不画")
check(E.sameShape(pixels: CGSize(width: 1080, height: 1920), video: CGSize(width: 1080, height: 1920)), "方向一致")
check(!E.sameShape(pixels: CGSize(width: 1920, height: 1080), video: CGSize(width: 1080, height: 1920)), "带旋转的不画")
check(E.mustRest(thermal: .serious, lowPower: false) && E.mustRest(thermal: .nominal, lowPower: true) && !E.mustRest(thermal: .fair, lowPower: false), "发热和低电量时停")
check(E.Mode().isOff && !E.Mode(interpolate: true).isOff, "默认关")
print("ENHANCE OK")
'''
with tempfile.TemporaryDirectory(ignore_cleanup_errors=True) as d:
    f = pathlib.Path(d) / "main.swift"; f.write_text(SRC + MAIN, encoding="utf-8")
    exe = pathlib.Path(d) / "t.exe"
    r = subprocess.run(["swiftc", "-swift-version", "5", str(f), "-o", str(exe)], capture_output=True, text=True, encoding="utf-8")
    assert r.returncode == 0, r.stdout + r.stderr
    r = subprocess.run([str(exe)], capture_output=True, text=True, encoding="utf-8", timeout=60)
    assert r.returncode == 0 and "ENHANCE OK" in r.stdout, r.stdout + r.stderr

player = (ROOT / "ShortVideoPlayer.swift").read_text(encoding="utf-8")
assert player.index("VideoSurface(player: player, fillWidth: fillsVideoPlane, onReady") < player.index("DYEnhanceSurface(player: player"), "处理后的画面要盖在系统画面上面"
assert "private var interpolates = false" in player and "private var upscales = false" in player, "两个功能默认关"
watch = (ROOT / "DDFirstFrameWatch.swift").read_text(encoding="utf-8")
assert "DYVideoEnhance.anyOn ? Self.drawable : nil" in watch, "没开时取帧格式不变"
print("video enhance passed")
