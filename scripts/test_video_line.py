#!/usr/bin/env python3
"""视频线路：节点归类、地址改写、先后顺序，以及指定线路时真去问节点（本地服务器，不联网）"""
import http.server, pathlib, socketserver, subprocess, sys, tempfile, threading
from urllib.parse import urlsplit, parse_qs
ROOT = pathlib.Path(__file__).resolve().parent.parent / "DouDuo"
SRC = (ROOT / "DYVideoLine.swift").read_text(encoding="utf-8")
BYTE, PARTNER, CN = "v5-dy-ov-experiment.zjcdn.com", "v5-hl-mly-ov.zjcdn.com", "v5-gz-a.douyinvod.com"
asked, lock = [], threading.Lock()

class H(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    def log_message(self, *a): pass
    def do_GET(self):
        q = parse_qs(urlsplit(self.path).query); near, line, vid = "aid" in q, q["line"][0], q["video_id"][0]
        with lock: asked.append((vid, near, line, self.headers.get("Cookie")))
        # 实测的分配规律：不带 aid 分到国内；带 aid 时 0 号是合作节点，其余是字节节点
        host = CN if not near else PARTNER if line == "0" else BYTE
        if vid == "swapped" and near: host = BYTE if line == "3" else PARTNER
        if vid == "cnonly": host = CN
        self.send_response(302); self.send_header("Location", f"https://{host}/sig/{vid}?x=1")
        self.send_header("Content-Length", "0"); self.end_headers()
class S(socketserver.ThreadingTCPServer):
    allow_reuse_address = True; daemon_threads = True
    def handle_error(self, *_): pass   # 客户端提前断开很正常；后台线程往 stderr 写会让 Python 退出时崩
srv = S(("127.0.0.1", 0), H); threading.Thread(target=srv.serve_forever, daemon=True).start()

MAIN = r'''
typealias L = DYVideoLine
func check(_ ok: Bool, _ what: String) { precondition(ok, what) }
check(L.family(ofHost: "v5-dy-ov-experiment.zjcdn.com") == .byte && L.family(ofHost: "v3-dy-o.zjcdn.com") == .byte, "字节节点")
check(L.family(ofHost: "v5-hl-mly-ov.zjcdn.com") == .partner, "合作节点")
check(L.family(ofHost: "v95-zj-a.douyinvod.com") == .domestic, "国内节点")
check(L.family(ofHost: "douyinvod.com.evil.example") == .unknown && L.family(ofHost: nil) == .unknown, "别的域名不认")

let raw = URL(string: "https://www.douyin.com/aweme/v1/play/?video_id=v0d00&line=0&file_id=a%2Bb&sign=9f%3D&is_play_url=1")!
let near = L.variant(raw, index: 1, nearby: true)
check(near.absoluteString == "https://www.douyin.com/aweme/v1/play/?video_id=v0d00&line=1&file_id=a%2Bb&sign=9f%3D&is_play_url=1&aid=6383", "只动 line 和 aid：\(near)")
check(L.variant(near, index: 1, nearby: true) == near, "重复改写不变")
let direct = URL(string: "https://v5-hl-mly-ov.zjcdn.com/abc/video/?a=1")!
check(!L.isRedirect(direct) && L.variant(direct, index: 2, nearby: true) == direct, "带签名的直连地址不能动")

check(L.auto.candidates([raw]).first == near, "自动：先按位置就近分配")
check(L.auto.candidates([raw]).contains(raw), "原地址始终兜底")
check(L.legacy.candidates([raw, direct]) == [raw, direct], "原来的方式一个字不改")
check(L.domestic.candidates([raw]).first == raw, "国内线路先用不带位置的地址")
for line in L.allCases {
    let c = line.candidates([raw, direct, raw])
    check(Set(c).count == c.count && c.contains(raw) && c.contains(direct), "\(line)：不重复、不丢地址")
}
check(!L.auto.picks && !L.legacy.picks && L.overseas.picks && L.partner.picks && L.domestic.picks, "只有指定线路才先问节点")

let port = CommandLine.arguments[1]
func play(_ id: String) -> URL { URL(string: "http://127.0.0.1:\(port)/aweme/v1/play/?video_id=\(id)&line=0&sign=s")! }
let done = DispatchSemaphore(value: 0)
Task.detached {
    let h = ["User-Agent": "t"]
    let a = await L.overseas.resolve(play("normal"), headers: h); check(a?.host == "v5-dy-ov-experiment.zjcdn.com", "海外 1：\(String(describing: a))")
    let b = await L.partner.resolve(play("normal"), headers: h); check(b?.host == "v5-hl-mly-ov.zjcdn.com", "海外 2：\(String(describing: b))")
    let c = await L.domestic.resolve(play("normal"), headers: h); check(c?.host == "v5-gz-a.douyinvod.com", "国内：\(String(describing: c))")
    let d = await L.overseas.resolve(play("swapped"), headers: h); check(d?.host == "v5-dy-ov-experiment.zjcdn.com", "第一次没分到就再问别的编号")
    let e = await L.overseas.resolve(play("cnonly"), headers: h); check(e == nil, "没有这条线路就说没有")
    let f = await L.auto.resolve(play("normal"), headers: h); check(f == nil, "自动不多问")
    done.signal()
}
done.wait()
print("LINE OK")
'''
with tempfile.TemporaryDirectory(ignore_cleanup_errors=True) as d:
    f = pathlib.Path(d) / "main.swift"; f.write_text(SRC + MAIN, encoding="utf-8")
    exe = pathlib.Path(d) / "t.exe"
    r = subprocess.run(["swiftc", "-swift-version", "5", str(f), "-o", str(exe)], capture_output=True, text=True, encoding="utf-8")
    assert r.returncode == 0, r.stdout + r.stderr
    for _ in range(4):   # Windows 版 Foundation 处理跳转偶尔自己崩（HTTPURLProtocol.swift），只为这个重来
        asked.clear()
        r = subprocess.run([str(exe), str(srv.server_address[1])], capture_output=True, text=True, encoding="utf-8", timeout=60)
        if "HTTPURLProtocol.swift" not in r.stderr: break
    assert r.returncode == 0 and "LINE OK" in r.stdout, r.stdout + r.stderr
assert all(c is None for *_, c in asked), "问节点时不能带登录信息"
assert len([1 for v, *_ in asked if v == "normal"]) == 3, "分配正常时每条线路只问一次"

cache = (ROOT / "DYStreamCache.swift").read_text(encoding="utf-8")
assert "line.candidates(e.sources)" in cache and "e.takeLineQuestion(line)" in cache
player = (ROOT / "ShortVideoPlayer.swift").read_text(encoding="utf-8")
assert "AVURLAsset(url: DYVideoLine.first(url)" in player
print("video line passed")
