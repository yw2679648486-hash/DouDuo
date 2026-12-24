#!/usr/bin/env python3
"""松手收尾曲线：接得上手指速度、不冲过头、不倒退、准时停住（纯计算）"""
import pathlib, subprocess, tempfile
ROOT = pathlib.Path(__file__).resolve().parent.parent / "DouDuo"
MAIN = r'''
func check(_ ok: Bool, _ what: String) { precondition(ok, what) }
let page = 852.0
var worst = 0.0
for turning in [true, false] {
    for left in stride(from: 5.0, through: page, by: 7) {
        for v in stride(from: -6000.0, through: 9000, by: 250) {
            for sign in [1.0, -1.0] {
                let c = DYSettleCurve(distance: left * sign, velocity: v * sign, page: page, turning: turning)
                check(c.duration >= 0.12 && c.duration <= 0.26 + 1e-9, "时长在 0.12–0.26 秒：\(c)")
                check(c.slope >= 0 && c.slope <= 3, "斜率不越界：\(c)")
                check(c.value(at: 0) == 0 && c.value(at: c.duration) == 1 && c.value(at: 9) == 1, "从起点到终点")
                var last = 0.0
                for i in 1...60 { let p = c.value(at: c.duration * Double(i) / 60); check(p >= last - 1e-12 && p <= 1 + 1e-12, "只往前走、不冲过头"); last = p }
            }
        }
    }
}
// 正常一甩：起步速度就是手指速度，不会突然窜出去
let flick = DYSettleCurve(distance: 700, velocity: 4500, page: page, turning: true)
let first = flick.value(at: 0.001) * 700 / 0.001
check(abs(first - 4500) < 150, "起步接着手指走：\(first)")
// 以前固定的先快后慢：同样这一甩，起步是手指的两倍多
check(3 * 700 / 0.21 > 4500 * 2, "旧曲线确实会窜")
// 慢拖过线再松手：不能磨蹭，一半时间内走完六成以上
let slow = DYSettleCurve(distance: 600, velocity: 0, page: page, turning: true)
check(slow.value(at: slow.duration / 2) > 0.6, "慢拖松手也利索")
// 弹回原位：手指还在往外带，先收住再回来，不猛地反向
let back = DYSettleCurve(distance: -120, velocity: 200, page: page, turning: false)
check(back.slope == 0, "弹回时从静止开始")
// 自动翻页：慢起慢停
let a = DYSettleCurve.advance
check(a.value(at: a.duration / 2) == 0.5 && a.value(at: 0.02) < 0.02, "自动翻页慢慢起步")
// 和 SwiftUI 的贝塞尔 (1/3, slope/3) (2/3, 1) 是同一条：左右切频道用它
for c in [flick, slow, back, a, .tap] {
    for i in 0...20 {
        let t = Double(i) / 20, u = 1 - t
        let bezier = 3 * u * u * t * (c.slope / 3) + 3 * u * t * t + t * t * t
        check(abs(bezier - c.value(at: t * c.duration)) < 1e-9, "两种写法一致")
    }
}
print("SETTLE OK")
'''
with tempfile.TemporaryDirectory(ignore_cleanup_errors=True) as d:
    f = pathlib.Path(d) / "main.swift"
    f.write_text((ROOT / "DYSettleCurve.swift").read_text(encoding="utf-8") + MAIN, encoding="utf-8")
    exe = pathlib.Path(d) / "t.exe"
    r = subprocess.run(["swiftc", "-swift-version", "5", "-O", str(f), "-o", str(exe)], capture_output=True, text=True, encoding="utf-8")
    assert r.returncode == 0, r.stdout + r.stderr
    r = subprocess.run([str(exe)], capture_output=True, text=True, encoding="utf-8", timeout=60)
    assert r.returncode == 0 and "SETTLE OK" in r.stdout, r.stdout + r.stderr
pager = (ROOT / "DYPagingSpeed.swift").read_text(encoding="utf-8")
assert "displayLink.targetTimestamp - startTime" in pager and "curve.value(at: elapsed)" in pager
feed = (ROOT / "DouyinFeedView.swift").read_text(encoding="utf-8")
assert "channelFraction" not in feed, "跟手进度不能再放回首页的状态里，会每动一下重算整页"
print("settle curve passed")
