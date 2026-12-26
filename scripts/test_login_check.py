#!/usr/bin/env python3
"""登录统一判断、复查、诊断记录、观看历史限频：编译真实的 DYLoginCheck / DYHistoryGate / DYCheckLog 跑一遍，再查接线。
不联网、不碰真实账号，时间都是假的。"""
import pathlib, shutil, subprocess, sys, tempfile
ROOT = pathlib.Path(__file__).resolve().parent.parent
R = ROOT / "DouDuo"
read = lambda n: (R / n).read_text(encoding="utf-8")
MAIN = r'''
import Foundation
struct DYUser: Equatable { var uid: String }
struct DYAweme { let id: String }
enum DYError: LocalizedError { case notReady, blocked(String), bad(String)
    var errorDescription: String? { if case .bad(let s) = self { return s }; return "x" } }
/// 可以手动放行的假请求
@MainActor final class Gate {
    var waiting: [CheckedContinuation<DYProfileReply, Never>] = []; var calls = 0
    func ask() async -> DYProfileReply { calls += 1; return await withCheckedContinuation { waiting.append($0) } }
    func reply(_ r: DYProfileReply) { waiting.removeFirst().resume(returning: r) }
}
@MainActor final class World {
    var session: String? = "A"; var ready = true; var now = Date(timeIntervalSince1970: 1_798_000_000)
    var prompts = 0; var waits: [(TimeInterval, CheckedContinuation<Void, Never>)] = []
    let log: DYCheckLog
    lazy var check = DYLoginCheck(env: .init(session: { self.session }, ready: { self.ready }, now: { self.now },
        wait: { s in await withCheckedContinuation { self.waits.append((s, $0)) } }, expired: { self.prompts += 1 }, log: log))
    init(_ dir: URL) { log = DYCheckLog(file: dir.appendingPathComponent(UUID().uuidString + ".json"), build: "175") }
    func pass(_ s: Double) { now = now.addingTimeInterval(s) }
    /// 时间走到复查那一刻
    func fire() async { guard !waits.isEmpty else { return }; let w = waits.removeFirst(); pass(w.0); w.1.resume(); await settle() }
    func settle() async { for _ in 0..<200 { await Task.yield() } }
    var verdicts: [DYCheckRow.Verdict] { log.rows.map(\.r) }
}
extension DYLoginCheck { static var live: Env { fatalError() } }
let out8 = DYProfileReply.signedOut(http: 200, code: 8)
let me = DYProfileReply.user(DYUser(uid: "1"), http: 200, code: 0)
let net = DYProfileReply.unsure(DYError.bad("超时"), http: -2, code: nil)
@main struct T { @MainActor static func main() async {
    setvbuf(stdout, nil, _IONBF, 0)
    let dir = URL(fileURLWithPath: CommandLine.arguments[1])
    func check(_ ok: Bool, _ m: String) { print((ok ? "PASS " : "FAIL ") + m); if !ok { exit(1) } }
    func ask(_ w: World, _ r: DYProfileReply) async -> String {
        do { return try await w.check.profile { r }.uid } catch is DYSignedOutReply { return "说没登录" } catch is DYNoLogin { return "本机没登录" } catch { return "没问清楚" }
    }

    // —— 两次、隔 30 秒 ——
    var w = World(dir)
    var a = await ask(w, out8)
    check(a == "说没登录" && w.check.state == .checking && w.prompts == 0, "第一次说没登录：只记着，不提示")
    w.pass(29); a = await ask(w, out8)
    check(w.check.state == .checking && w.prompts == 0 && w.verdicts.last == .soon, "29 秒后又说一次：不算第二次")
    w.pass(1); a = await ask(w, out8)
    check(w.check.state == .expired && w.prompts == 1, "满 30 秒再说一次：提示重新登录")
    w.pass(60); a = await ask(w, out8)
    check(w.prompts == 1, "同一份登录只提示一次")
    a = await ask(w, me)
    check(a == "1" && w.check.state == .ok, "后来又读到资料：恢复正常")

    // 请求发出得早、回来得晚：不能当第二次
    w = World(dir); var g = Gate()
    let slow = Task { try? await w.check.profile { await g.ask() } }
    await w.settle(); w.pass(5)
    g.reply(out8); _ = await slow.value; await w.settle()
    let late = Task { try? await w.check.profile { await g.ask() } }
    await w.settle(); w.pass(40); g.reply(out8); _ = await late.value
    check(w.prompts == 0 && w.verdicts.last == .soon, "第二次要是第一次之后 30 秒才发出去的请求，回来得晚不算")

    // 不清楚的不算、也不清掉
    w = World(dir)
    _ = await ask(w, out8); w.pass(31); a = await ask(w, net)
    check(a == "没问清楚" && w.check.state == .checking && w.prompts == 0, "超时、断网不算")
    _ = await ask(w, out8)
    check(w.prompts == 1, "中间没问清楚不影响前一次")
    w = World(dir)
    _ = await ask(w, out8); w.pass(31); _ = await ask(w, me); w.pass(31); _ = await ask(w, out8)
    check(w.prompts == 0 && w.check.state == .checking, "中间成功过一次：从头算")
    w = World(dir)
    _ = await ask(w, out8); w.pass(31 * 60); _ = await ask(w, out8)
    check(w.prompts == 0, "隔了半小时以上的不拿来凑")
    w = World(dir); w.ready = false
    _ = await ask(w, out8); w.pass(31); _ = await ask(w, out8)
    check(w.prompts == 0 && w.check.state == .unknown, "在后台、没网时说的不算")
    w = World(dir); w.session = nil
    a = await ask(w, out8); w.pass(31); _ = await ask(w, out8)
    check(a == "本机没登录" && w.prompts == 0, "本机本来就没登录：直说，不当成失效")

    // —— 自动复查只有一次 ——
    w = World(dir); g = Gate()
    let first = Task { try? await w.check.profile { await g.ask() } }
    await w.settle(); g.reply(out8); _ = await first.value; await w.settle()
    check(w.waits.count == 1 && w.waits[0].0 > 30, "第一次之后安排一次复查，超过 30 秒")
    let settled = Task { await w.check.settled() }
    await w.fire()
    check(g.calls == 2, "到点补查一次")
    g.reply(out8); let end = await settled.value
    check(end == .expired && w.prompts == 1 && w.waits.isEmpty, "复查也说没登录：提示，之后不再查")
    w = World(dir); g = Gate()
    let f2 = Task { try? await w.check.profile { await g.ask() } }
    await w.settle(); g.reply(out8); _ = await f2.value; await w.settle()
    await w.fire(); g.reply(net); await w.settle()
    check(w.check.state == .unknown && w.waits.isEmpty && g.calls == 2, "补查没问清楚：不追着问")
    w = World(dir); g = Gate()
    let f3 = Task { try? await w.check.profile { await g.ask() } }
    await w.settle(); g.reply(out8); _ = await f3.value; await w.settle()
    w.pass(31); _ = await ask(w, me); await w.fire()
    check(g.calls == 1, "别处已经读成功：不再补查")

    // —— 同时来读的共用一次 ——
    w = World(dir); g = Gate()
    let p = (0..<5).map { _ in Task { try? await w.check.profile { await g.ask() } } }
    await w.settle()
    check(g.calls == 1, "同一份登录、同时 5 处来读：只发一次请求")
    p[0].cancel(); await w.settle(); g.reply(me)
    var got: [String?] = []; for t in p { got.append(await t.value?.uid) }
    check(got.dropFirst().allSatisfy { $0 == "1" }, "一处关掉不影响别处")
    let again = Task { try? await w.check.profile { await g.ask() } }
    await w.settle(); check(g.calls == 2, "上一次回来后再读：重新发"); g.reply(me); _ = await again.value

    // —— 换号、登录变过 ——
    w = World(dir); g = Gate()
    let old = Task { try? await w.check.profile { await g.ask() }.uid }
    await w.settle()
    w.session = "B"; w.check.reset(); w.session = "A"; w.check.reset()
    let fresh = Task { try? await w.check.profile { await g.ask() }.uid }
    await w.settle()
    check(g.calls == 2, "A→B→A：换回来以后的新请求不借用换号前的那次")
    g.reply(out8); await w.settle()
    check(w.check.state == .unknown && w.waits.isEmpty && w.verdicts == [.discarded], "换号前的迟到回答：不判断、不安排复查，只记一笔作废")
    g.reply(me); let freshUID = await fresh.value; await w.settle()
    let oldUID = await old.value
    check(freshUID == "1" && w.check.state == .ok, "新的那次照常")
    check(oldUID == "1" && g.calls == 2 || g.calls == 3, "旧的调用者改用现在这一代的结果")
    // 只有旧请求在路上，换回同一份登录：35 秒后新一代第一次说没登录，不能算第二次
    w = World(dir)
    let ww = w
    a = await { do { return try await ww.check.profile { if ww.verdicts.isEmpty { ww.check.reset() }; return out8 }.uid } catch { return "没有用户" } }()
    check(a == "没有用户" && w.verdicts.first == .discarded && w.verdicts.filter { $0 == .first }.count == 1, "请求途中 reset：旧结果作废，按新一代重新问")
    w = World(dir); g = Gate()
    let o2 = Task { try? await w.check.profile { await g.ask() }.uid }
    await w.settle(); w.check.reset(); g.reply(out8); await w.settle()
    check(w.check.state == .unknown && g.calls == 2, "迟到的「没登录」没有让新一代进入复查")
    w.pass(35); g.reply(out8); _ = await o2.value
    check(w.check.state == .checking && w.prompts == 0, "35 秒后新一代第一次说没登录：只算第一次，不提示")
    // 旧代的成功结果也不能给旧调用者
    w = World(dir); g = Gate()
    let o3 = Task { try? await w.check.profile { await g.ask() }.uid }
    await w.settle(); w.check.reset(); g.reply(.user(DYUser(uid: "旧账号"), http: 200, code: 0)); await w.settle()
    g.reply(me); let o3uid = await o3.value
    check(o3uid == "1", "旧一代读到的用户不返回给调用者")
    w = World(dir); g = Gate()
    let o4 = Task { () -> String in do { return try await w.check.profile { await g.ask() }.uid } catch { return error.localizedDescription } }
    await w.settle(); w.check.reset(); g.reply(me); await w.settle(); w.check.reset(); g.reply(me)
    let o4text = await o4.value
    check(o4text.contains("登录刚变过") && g.calls == 2 && w.check.state == .unknown, "连着换两次：请再试，不无限重发")
    // 等复查的时候换号：到点什么都不做
    w = World(dir); g = Gate()
    let o5 = Task { try? await w.check.profile { await g.ask() } }
    await w.settle(); g.reply(out8); _ = await o5.value; await w.settle()
    w.check.reset(); await w.fire()
    check(g.calls == 1 && w.check.state == .unknown, "等复查时换了号：不再查")
    // 没有 reset，只是登录信息变了
    w = World(dir); g = Gate()
    let o6 = Task { try? await w.check.profile { await g.ask() }.uid }
    await w.settle(); w.session = "B"; g.reply(out8); await w.settle()
    check(g.calls == 2 && w.prompts == 0 && w.verdicts == [.discarded], "请求途中登录信息变了：重问")
    g.reply(me); let o6uid = await o6.value; check(o6uid == "1", "重问的结果有用")

    // —— 从备份写回：待核验 ——
    w = World(dir); g = Gate()
    let r1 = Task { await w.check.restored(account: "1") { await g.ask() } }
    await w.settle(); check(w.check.state == .restored, "写回后先是待核验"); g.reply(me); await r1.value
    check(w.check.state == .ok && w.verdicts == [.restored, .confirmed], "读到原来那个账号才算恢复")
    w = World(dir)
    await w.check.restored(account: "2") { me }
    check(w.check.state == .unknown && w.verdicts.last == .mismatch, "读到别的账号：不算恢复")
    w = World(dir)
    await w.check.restored(account: "1") { net }
    check(w.check.state == .restored, "没问清楚：还是待核验")
    _ = await ask(w, me); check(w.verdicts.last == .confirmed, "之后哪里读到了再确认")

    // —— 诊断记录 ——
    w = World(dir)
    for i in 0..<230 { w.log.add(.operation, "limited", http: 200, code: i, .limited) }
    check(w.log.rows.count == 200 && w.log.rows.first?.c == 30, "最多留 200 条")
    let cw = World(dir); _ = await ask(cw, me); _ = await ask(cw, me); cw.session = "SECRET-B"; _ = await ask(cw, me); cw.session = nil; _ = await ask(cw, out8)
    check(cw.log.rows.map(\.s) == [.first, .same, .changed, DYCheckRow.Credential.none], "只记登录信息有没有、变没变")
    let url = cw.log.export(settings: ["a": "b"])!, text = try! String(contentsOf: url, encoding: .utf8)
    check(!text.contains("SECRET") && !text.contains("http://") && !text.contains("https://") && text.contains("profile/self") && text.contains("\"build\" : \"175\""), "导出里没有登录信息和网址")
    let keys = Set(((try! JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [String: Any])["rows"] as! [[String: Any]]).flatMap(\.keys))
    check(keys.isSubset(of: ["t", "v", "k", "e", "h", "c", "s", "r", "n"]), "每条只有这几项")
    cw.log.clear(); check(cw.log.rows.isEmpty && cw.log.export(settings: [:]) == nil, "能清空")

    // —— 观看历史多久同步一次 ——
    typealias H = DYHistoryGate
    let d = UserDefaults(suiteName: "history-\(UUID().uuidString)")!
    var uid: String? = "u1", online = true, now = Date(timeIntervalSince1970: 1_798_000_000), asked: [String] = [], seen: Set<String> = [], session: String? = "A"
    var pages: (String) -> H.Reply = { _ in .failed(http: -1, code: nil) }
    var during: () -> Void = {}
    let hlog = DYCheckLog(file: dir.appendingPathComponent("h.json"), build: "175")
    let pull = DYHistoryPull(session: { session }, account: { uid }, online: { online }, page: { asked.append($0); during(); return pages($0) },
                             mark: { seen.insert($0).inserted }, now: { now }, defaults: d, log: hlog)
    func run(first: Bool = true) async -> DYHistoryPull.Result { asked = []; return await pull.run(first: first) }
    online = false; var res = await run()
    check(res == .notYet && asked.isEmpty && H.load("u1", d) == H(), "没网：不发，也不算试过")
    online = true; session = nil; res = await run(); check(res == .notYet && H.load("u1", d) == H(), "没登录：不算试过"); session = "A"
    res = await run(); check(res == .failed && asked == ["0"], "第 1 页失败：马上停")
    var tries = 0
    for _ in 0..<40 { now += 15; _ = await run(); tries += asked.count }
    check(tries == 1 && now.timeIntervalSince1970 - 1_798_000_000 == 600, "第一次没成功：10 分钟内一次都不再问，满 10 分钟才再试")
    // 重开 App：换一个新的值照样读到
    now += 599; res = await DYHistoryPull(session: { session }, account: { uid }, online: { true }, page: { asked.append($0); return pages($0) }, mark: { _ in true }, now: { now }, defaults: d, log: hlog).run(first: true)
    check(res == .notYet, "重开 App 也接着算")
    uid = "u2"; res = await run(); check(res == .failed, "别的账号各算各的")
    uid = "u1"; res = await run(); check(res == .notYet && asked.isEmpty, "切回来不会马上又问")
    now += 601
    pages = { $0 == "0" ? .page([DYAweme(id: "a"), DYAweme(id: "b")], cursor: "1", hasMore: true, http: 200) : .failed(http: 200, code: nil) }
    res = await run(); check(res == .failed && asked == ["0", "1"] && seen == ["a", "b"], "第 2 页失败：停，前面的照记")
    now += 300; res = await run(); check(asked.isEmpty, "第 2 页失败也要等满 10 分钟")
    now += 301
    pages = { .page([DYAweme(id: "p" + $0)], cursor: String(Int($0)! + 1), hasMore: true, http: 200) }
    res = await run(); check(res == .done(3) && asked == ["0", "1", "2"], "首次最多 3 页")
    now += 601; res = await run(first: false); check(asked == ["0"], "之后只补 1 页")
    // 要验证
    now += 601; pages = { _ in .limited(http: 403, code: nil) }
    res = await run(); check(res == .limited && asked.count == 1 && hlog.rows.last?.r == .paused, "403、要验证：停下")
    tries = 0; let paused = now
    while now.timeIntervalSince(paused) < 12 * 3600 - 1 { now += 1800; if now.timeIntervalSince(paused) >= 12 * 3600 { break }; _ = await run(); tries += asked.count }
    check(tries == 0, "12 小时内不再问")
    now = paused + 12 * 3600; res = await run(); check(res == .limited && asked.count == 1, "满 12 小时只试一次、一页")
    now += 3600; res = await run(); check(asked.isEmpty, "还是不行：再停 12 小时")
    now += 12 * 3600; pages = { _ in .failed(http: -1, code: nil) }; res = await run(); check(res == .failed && asked.count == 1, "再试时断网")
    now += 1200; res = await run(); check(asked.isEmpty, "试探没成功也算用掉这一次")
    uid = "u2"; res = await run(); check(asked.count == 1, "只停出问题的那个账号"); uid = "u1"
    var gate = H.load("u1", d); gate.succeeded(); H.store(gate, "u1", d)
    now += 601; pages = { _ in .page([], cursor: "0", hasMore: false, http: 200) }; res = await run()
    check(res == .done(0), "验证过、重新登录后恢复")
    // 途中换号
    now += 601; seen = []; pages = { _ in .page([DYAweme(id: "x")], cursor: "1", hasMore: true, http: 200) }; during = { uid = "u3" }
    res = await run(); check(res == .discarded && seen.isEmpty, "途中换号：结果不要，不记到新账号头上")
    uid = "u1"; now += 601; during = { session = "B" }; res = await run(); check(res == .discarded && seen.isEmpty, "途中登录变了：不要"); during = {}; session = "A"
    now -= 86400; res = await run(); check(res != .notYet, "手机时间往回调过，不会卡住")
    check(hlog.rows.allSatisfy { $0.k == .history }, "每次尝试都有记录")
} }
'''
swiftc = shutil.which("swiftc") or "D:/tool/Swift/bin/swiftc.exe"
with tempfile.TemporaryDirectory(ignore_cleanup_errors=True) as t:
    t = pathlib.Path(t); (t / "T.swift").write_text(MAIN, encoding="utf-8")
    b = subprocess.run([swiftc, "-swift-version", "5", "-parse-as-library", "-o", str(t / "t.exe"), str(t / "T.swift")] + [str(R / n) for n in ("DYLoginCheck.swift", "DYHistoryGate.swift", "DYCheckLog.swift")],
                       capture_output=True, text=True, encoding="utf-8", errors="replace")
    if b.returncode: print("FAIL 编译", "\n".join(l for l in (b.stdout + b.stderr).splitlines() if "error:" in l)[-4000:]); sys.exit(1)
    r = subprocess.run([str(t / "t.exe"), str(t)], capture_output=True, text=True, encoding="utf-8", errors="replace", timeout=100); print(r.stdout, end=""); bad = r.returncode != 0
    if bad: print(r.stderr[-1500:])
def has(ok, m):
    global bad
    print(("PASS " if ok else "FAIL ") + m); bad |= not ok
x, g, acc, re_, w, host, lg, pv = (read(n) for n in ("DouyinExtras.swift", "DYSessionGuard.swift", "DYAccounts.swift", "DYRelogin.swift", "DYWatchSync.swift", "DYRecommendFeedHost.swift", "DYAppLogin.swift", "DYPassportVerify.swift"))
has("try await DYLoginCheck.shared.profile { await self.askProfile() }" in x, "读自己资料只有这一个入口")
ask = x[x.index("func askProfile()"):x.index("func historyPage(")]
has("if let code = r.code, code == 8 { return .signedOut" in ask and "contains(" not in ask, "只认业务码 8，不看提示文字")
has(acc.count("DYLoginCheck.shared.reset()") == 2 and acc.index("DYLoginCheck.shared.reset()") < acc.index("deleteCookie(c)"), "退出、切号一开始就作废，登录变了再作废一次")
has("if before != now { DYLoginCheck.shared.reset() }" in g, "登录信息变了也作废")
has(g.count("await verifyRestored()") + g.count("await self.verifyRestored()") == 2 and g.count("lost()") >= 3, "写回备份后待核验；恢复不了就提示登录")
has(".task { if DYSessionWatch.shared.takePendingLost()" in g, "启动时界面没好也不会漏提示")
has("autoLoginShown" in x and "profile 未登录" not in x and 'contains("未登录") == true' not in x, "「我的」一次说没登录不再弹登录页")
has("catch is DYSignedOutReply" in re_ and "DYLoginCheck.shared.settled()" in re_ and "saysLoggedOut" not in re_, "评论恢复用同一个判断")
for n in sorted(R.glob("*.swift")):
    s = n.read_text(encoding="utf-8")
    has('throw DYError.bad("抖音未登录' not in s, f"{n.name} 不拿单个接口说全局没登录") if 'throw DYError.bad("抖音未登录' in s else None
has("myList(.history" not in w and "DYHistoryGate" in w and "interval" not in w.split("enum DYWatchHistorySync")[1], "历史同步只走新的限频")
h = x[x.index("func historyPage("):]; h = h[:h.index("\n    }\n")]
has("attempts: 1, fallback: false" in h and "p.status == 403" in h and "p.code == 0" in h, "只发一次；403 和要验证单独认；业务码 0 才算成功")
has("DYWatchHistorySync.lift(me.uid)" in lg and pv.count("DYWatchHistorySync.lift()") == 2, "重新登录、做完验证才解除")
log = read("DYCheckLog.swift")
has("_ endpoint: StaticString" in log and "URLSession" not in log and "UIActivity" not in log and "DYLiveModel" not in log, "接口代号写死在代码里；不上传")
scr = read("DYCheckLogScreen.swift")
has("ShareLink(item: exported)" in scr and "DYCheckLogScreen()" in read("DYSettingsScreen.swift"), "手动导出，设置里有入口")
sys.exit(bad)
