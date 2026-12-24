#!/usr/bin/env python3
"""境外线路被限速时换线路
真机日志：首字节 20ms 就到，后面十几 KB/s，一段要传一分钟，画面卡住。
这里起本地服务器（127.0.0.1 = 慢节点，localhost = 快节点），真跑下载循环：
换线路后字节不重不漏、别的清晰度不混进来、没得换时慢也要下完、自己网慢时不来回折腾。"""
import http.server, os, pathlib, socketserver, subprocess, sys, tempfile, threading, time
from concurrent.futures import ThreadPoolExecutor
R = pathlib.Path(__file__).resolve().parent.parent / "DouDuo"
s = (R / "DYStreamCache.swift").read_text(encoding="utf-8")
plan = (R / "DYStreamPlan.swift").read_text(encoding="utf-8")
line = (R / "DYVideoLine.swift").read_text(encoding="utf-8")

def cut(a, b):
    i = s.index(a); return s[i:s.index(b, i)]

DATA = bytes((i * 7 + i // 256) % 256 for i in range(1 << 20))
OTHER = bytes(700_000)
hits, lock = {}, threading.Lock()
class H(http.server.BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def do_GET(self):
        _, case, kind = self.path.split("/")
        slow = self.headers["Host"].startswith("127.")
        with lock: hits.setdefault(case, []).append((kind, "slow" if slow else "fast"))
        if kind == "play":
            self.send_response(302); self.send_header("Location", f"http://127.0.0.1:{port}/{case}/v")
            self.send_header("Content-Length", "0"); self.end_headers(); return
        data = OTHER if kind == "other" else DATA
        a, b = (int(x) for x in self.headers["Range"].split("=")[1].split("-"))
        b = min(b, len(data) - 1); body = data[a:b + 1]
        self.send_response(206); self.send_header("Content-Range", f"bytes {a}-{b}/{len(data)}")
        self.send_header("Content-Length", str(len(body))); self.end_headers()
        rate = 40 if case in ("only", "mismatch") else 13     # KB/s
        try:
            if not slow: self.wfile.write(body); return
            for i in range(0, len(body), rate * 256):
                self.wfile.write(body[i:i + rate * 256]); self.wfile.flush(); time.sleep(0.25)
        except OSError: pass
class S(socketserver.ThreadingTCPServer):
    allow_reuse_address = True; daemon_threads = True
srv = S(("127.0.0.1", 0), H); port = srv.server_address[1]
threading.Thread(target=srv.serve_forever, daemon=True).start()

stubs = r'''
struct DYAweme { var id: String; var duration: Double }
enum DYLiveModel { static func log(_ s: String) { print(s); fflush(stdout) } }
enum DYMedia { static let headers = ["User-Agent": "t"] }
enum DDPerfExperiment { static func off(_ s: String) -> Bool { false } }
final class DYStreamStore: @unchecked Sendable {
    static let shared = DYStreamStore()
    static let dir = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
    func isCurrent(_ id: String) -> Bool { true }
    func currentNeedsBandwidth() -> Bool { false }
    func noteFetched(_ n: Int64) {}
    func finishIfComplete(_ e: DYStreamEntry) {}
}
'''
loader = ("final class DYStreamLoader: @unchecked Sendable {\n"
    + cut("    private static func makeSession()", "    /// 正在收数据的连接（回前台时要整批作废）")
    + "    private var live: [ObjectIdentifier: DYChunkStream] = [:]\n    private let lock = NSLock()\n"
    + cut("    private func track(", "    /// App 挂起时系统")
    + cut("    /// 换线路时换一个新会话", "    private let lock = NSLock()\n    private var tasks")
    + cut("    /// 拉一段网络数据：写进稀疏文件", "/// 快进排查日志").replace("private func download", "func download"))
main = r'''
let port = CommandLine.arguments[1], name = CommandLine.arguments[3]
func u(_ host: String, _ kind: String) -> URL { URL(string: "http://\(host):\(port)/\(name)/\(kind)")! }
func sample(_ i: Int) -> UInt8 { let v: Int = i * 7 + i / 256; return UInt8(v % 256) }
let want = Data((0..<1_048_576).map(sample))
func fetch(_ e: DYStreamEntry, _ r: Range<Int64>) async throws -> Double {
    let t0 = Date(); var fed = Data()
    try await DYStreamLoader.one.download(e, r, sink: { fed.append($0) })
    precondition(fed == want[Int(r.lowerBound)..<Int(r.upperBound)], "\(name): 喂给播放器的字节不对 \(fed.count)")
    precondition(e.read(r.lowerBound, Int(r.upperBound - r.lowerBound)) == fed, "\(name): 写进文件的字节不对")
    return Date().timeIntervalSince(t0)
}
extension DYStreamLoader { static let one = DYStreamLoader() }
func run() async throws {
    let alt: [URL] = name == "switch" ? [u("localhost", "v")] : name == "mismatch" ? [u("localhost", "other")] : []
    let e = DYStreamEntry(key: name, item: .init(id: "case-" + name, duration: 5), sources: [u("localhost", "play")] + alt)
    let size: Int64 = name == "switch" ? 1 << 19 : 400 * 1024
    let a = try await fetch(e, 0..<size)
    print("RESULT", name, "first", a)
    if name == "switch" {
        precondition(a < 7, "换线路后应很快下完，实际 \(a)s")
        let b = try await fetch(e, size..<(1 << 20))
        print("RESULT", name, "second", b)
        precondition(b < 2, "后面的段不该再走慢节点，实际 \(b)s")
        precondition(e.complete, "应拼齐")
    }
}
let done = DispatchSemaphore(value: 0)
Task.detached { do { try await run() } catch { print("ERR", error); exit(3) }; done.signal() }
done.wait()
// 纯判定
typealias P = DYStreamPlan
precondition(P.lineTooSlow(window: 2.5, received: 40_000, remaining: 900_000, bytesPerSecond: 250_000))
precondition(!P.lineTooSlow(window: 1, received: 0, remaining: 900_000, bytesPerSecond: 250_000), "时间不够不判")
precondition(!P.lineTooSlow(window: 2.5, received: 5_000_000, remaining: 900_000, bytesPerSecond: 250_000))
precondition(!P.lineTooSlow(window: 2.5, received: 40_000, remaining: 10_000, bytesPerSecond: 250_000), "快下完不换")
precondition(!P.lineTooSlow(window: 2.5, received: 500_000, remaining: 900_000, bytesPerSecond: 60_000), "低码率够看就不换")
let h = DYLineHealth(), t = Date()
precondition(h.noteSlow("a", now: t) && h.isSlow("a", now: t) && !h.isSlow("b", now: t))
precondition(!h.isSlow("a", now: t.addingTimeInterval(P.slowHostPenalty + 1)), "过期要放回")
precondition(!h.noteSlow("b", now: t.addingTimeInterval(5)) && !h.isSlow("a", now: t), "刚换过还慢 = 自己网慢，不再换")
precondition(!h.noteSlow("b", now: t.addingTimeInterval(30)), "暂停期内不换")
precondition(h.noteSlow("b", now: t.addingTimeInterval(70)), "暂停过后恢复")
print("CASE OK")
'''
src = ("import Foundation\n#if canImport(FoundationNetworking)\nimport FoundationNetworking\n#endif\n"
    + plan.replace("import Foundation\n", "") + line.replace("import Foundation\n", "") + stubs + cut("final class DYStreamEntry", "/// 所有条目的登记处")
    + cut("actor DYStreamGate", "final class DYLineHealth").rsplit("///", 1)[0]
    + cut("final class DYLineHealth", "final class DYStreamLoader") + loader
    + s[s.index("final class DYChunkStream"):] + main)
if sys.platform != "darwin":
    # 开源版 Foundation 不认任务级 delegate，测试里改挂在会话上；苹果系统上跑的是原样代码
    a = "let t = session.dataTask(with: request)\n        t.delegate = self\n"
    assert a in src
    src = src.replace(a, "let t = URLSession(configuration: session.configuration, delegate: self, delegateQueue: nil).dataTask(with: request)\n")
fails = []
with tempfile.TemporaryDirectory(ignore_cleanup_errors=True) as d:
    f = pathlib.Path(d) / "main.swift"; f.write_text(src, encoding="utf-8")
    exe = pathlib.Path(d) / ("t.exe" if os.name == "nt" else "t")
    r = subprocess.run(["swiftc", "-suppress-warnings", "-swift-version", "5", str(f), "-o", str(exe)], capture_output=True, text=True, encoding="utf-8", errors="replace")
    if r.returncode: print("\n".join(x for x in (r.stdout + r.stderr).splitlines() if "error:" in x) or (r.stdout + r.stderr)[-3000:]); sys.exit("编译失败")
    def case(n):
        w = pathlib.Path(d) / n; w.mkdir()
        try:
            return n, subprocess.run([str(exe), str(port), str(w), n], capture_output=True, text=True, encoding="utf-8", errors="replace", timeout=40)
        except subprocess.TimeoutExpired as e:
            out = e.stdout or b""
            return n, subprocess.CompletedProcess([], 1, out if isinstance(out, str) else out.decode("utf-8", "replace"), "超时")
    with ThreadPoolExecutor(3) as pool:
        for n, r in pool.map(case, ["switch", "only", "mismatch"]):
            ok = r.returncode == 0 and "CASE OK" in r.stdout
            print(("PASS " if ok else "FAIL ") + n, hits.get(n)); print(r.stdout[-1500:], r.stderr[-1500:] if not ok else "")
            if not ok: fails.append(n)
if sum(k == ("v", "slow") for k in hits["switch"]) != 1: fails.append("switch：慢节点只该连一次")
print("FAILS", fails); sys.exit(bool(fails))
