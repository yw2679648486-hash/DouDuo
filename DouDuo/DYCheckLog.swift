import Foundation

/// 登录诊断：只记「什么时候、问了哪个接口、回了什么码、怎么判断的」，用来查频繁掉登录。
/// 只存这台手机，最多 200 条，自己点导出才会有文件。不记账号、昵称、接口原文、网址和登录信息，也不带完整日志。
struct DYCheckRow: Codable, Equatable, Identifiable {
    /// 问的是哪一类
    enum Kind: String, Codable {
        case profile, session, operation, history, phone
        var title: String {
            switch self {
            case .profile: "账号资料"
            case .session: "本机登录信息"
            case .operation: "单个操作"
            case .history: "观看历史同步"
            case .phone: "手机端匿名实验"
            }
        }
    }
    /// 本机有没有登录信息、和上次比变了没有（只在内存里比，不存内容）
    enum Credential: String, Codable { case none, first, same, changed }
    /// 判断结果：固定的几种，不会带出别的内容
    enum Verdict: String, Codable {
        case ok, first, soon, expired, unsure, discarded
        case gone, restored, notRestored, confirmed, mismatch
        case limited
        case started, done, failed, paused, probe, lifted
        case asked, got, repeated, fallback, off, on
        var title: String {
            switch self {
            case .ok: "登录正常"
            case .first: "抖音说没登录，先记一次，等复查"
            case .soon: "还是说没登录，但离上次不到 30 秒，不算第二次"
            case .expired: "隔 30 秒以上两次都说没登录，提示重新登录"
            case .unsure: "没问清楚，不算数"
            case .discarded: "期间换了账号、登录变了，或者不在前台、没网，不算数"
            case .gone: "本机登录信息不见了（不是 App 删的）"
            case .restored: "用本机备份写回，待核验"
            case .notRestored: "没有能用的备份，提示重新登录"
            case .confirmed: "核验通过，确实恢复了"
            case .mismatch: "读到的不是原来那个账号"
            case .limited: "抖音没放行这一次操作，不代表掉登录"
            case .started: "开始同步"
            case .done: "同步成功"
            case .failed: "没成功，十分钟后再说"
            case .paused: "抖音要求验证，先停下"
            case .probe: "停了 12 小时，试一次"
            case .lifted: "验证或重新登录过，恢复同步"
            case .asked: "请求一次"
            case .got: "拿到新内容"
            case .repeated: "全是重复的"
            case .fallback: "回退，改放平时的推荐"
            case .off: "关掉实验"
            case .on: "打开实验"
            }
        }
    }
    /// 秒
    var t: Int
    /// 构建号
    var v: String
    var k: Kind
    /// 接口代号，写死在代码里的
    var e: String
    var h: Int?
    var c: Int?
    var s: Credential?
    var r: Verdict
    /// 条数
    var n: Int?
    var id = UUID()
    private enum CodingKeys: String, CodingKey { case t, v, k, e, h, c, s, r, n }
}

@MainActor
final class DYCheckLog {
    static let shared = DYCheckLog()
    nonisolated static let keep = 200
    nonisolated static let notes = ["t": "时间（秒）", "v": "构建号", "k": "profile 账号资料 / session 本机登录信息 / operation 单个操作 / history 观看历史 / phone 手机端匿名实验",
                                    "e": "接口代号", "h": "HTTP 状态，负数是没连上", "c": "业务码", "s": "本机登录信息 none 没有 / first 首次看到 / same 没变 / changed 变了", "r": "判断", "n": "条数"]
    private let file: URL
    private let build: String
    private var cached: [DYCheckRow]?
    private let queue = DispatchQueue(label: "douduo.check-log", qos: .utility)

    init(file: URL? = nil, build: String = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "") {
        self.file = file ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("diagnostics", isDirectory: true).appendingPathComponent("login-check.json")
        self.build = build
    }

    var rows: [DYCheckRow] {
        if let cached { return cached }
        let list = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode([DYCheckRow].self, from: $0) } ?? []
        cached = list
        return list
    }

    func add(_ kind: DYCheckRow.Kind, _ endpoint: StaticString, http: Int? = nil, code: Int? = nil, credential: DYCheckRow.Credential? = nil,
             _ verdict: DYCheckRow.Verdict, count: Int? = nil, now: Date = Date()) {
        let row = DYCheckRow(t: Int(now.timeIntervalSince1970), v: build, k: kind, e: "\(endpoint)", h: http, c: code, s: credential, r: verdict, n: count)
        let list = Array((rows + [row]).suffix(Self.keep))
        cached = list
        write(list)
    }

    func clear() {
        cached = []
        let file = file
        queue.async { try? FileManager.default.removeItem(at: file) }
    }

    private func write(_ list: [DYCheckRow]) {
        let file = file
        queue.async {
            guard let data = try? JSONEncoder().encode(list) else { return }
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: file, options: .atomic)
        }
    }

    private struct Box: Encodable {
        let build: String
        let notes: [String: String]
        let verdicts: [String: String]
        let settings: [String: String]
        let rows: [DYCheckRow]
    }

    /// 只在用户点了导出时调用：写一份到临时文件夹
    func export(settings: [String: String], now: Date = Date()) -> URL? {
        let list = rows
        guard !list.isEmpty else { return nil }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd_HHmm"
        let used = Dictionary(list.map { ($0.r.rawValue, $0.r.title) }, uniquingKeysWith: { a, _ in a })
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("登录诊断_\(f.string(from: now)).json")
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(Box(build: build, notes: Self.notes, verdicts: used, settings: settings, rows: list)),
              (try? data.write(to: out, options: .atomic)) != nil else { return nil }
        return out
    }
}
