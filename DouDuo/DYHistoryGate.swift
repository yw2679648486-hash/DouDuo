import Foundation

/// 观看历史多久能同步一次：按账号记，重开 App、切换账号都接着算。
/// 174 以前第一次没成功时会一直当成「第一次」，停在视频页约每 30 秒就再问一次。
struct DYHistoryGate: Codable, Equatable {
    /// 两次尝试至少隔 10 分钟，第一次没成功也一样
    static let gap: TimeInterval = 10 * 60
    /// 抖音要求验证后停 12 小时，再试一次
    static let pause: TimeInterval = 12 * 3600
    static let firstPages = 3
    static let key = "douyin_history_gate_v1"

    enum Kind { case normal, probe }
    var tried: TimeInterval?
    var paused: TimeInterval?

    func allows(_ now: Date) -> Kind? {
        let t = now.timeIntervalSince1970
        // 手机时间被往回调过也不会一直卡住
        if let tried, abs(t - tried) < Self.gap { return nil }
        guard let paused else { return .normal }
        return abs(t - paused) >= Self.pause ? .probe : nil
    }

    /// 马上就要发请求了
    mutating func begin(_ now: Date) {
        tried = now.timeIntervalSince1970
        // 12 小时只试这一次：没成功就再等 12 小时
        if paused != nil { paused = now.timeIntervalSince1970 }
    }
    mutating func limited(_ now: Date) { paused = now.timeIntervalSince1970 }
    mutating func succeeded() { paused = nil }

    /// 一页的回答
    enum Reply {
        case page([DYAweme], cursor: String, hasMore: Bool, http: Int)
        /// 明确要求验证，或者 HTTP 403
        case limited(http: Int, code: Int?)
        /// 超时、空包、别的业务码：下次再说
        case failed(http: Int?, code: Int?)
    }

    static func load(_ uid: String, _ d: UserDefaults = .standard) -> DYHistoryGate {
        all(d)[uid] ?? DYHistoryGate()
    }
    static func store(_ gate: DYHistoryGate, _ uid: String, _ d: UserDefaults = .standard) {
        var box = all(d)
        box[uid] = gate
        if box.count > 20, let old = box.filter({ $0.key != uid }).min(by: { ($0.value.tried ?? 0) < ($1.value.tried ?? 0) })?.key { box[old] = nil }
        if let data = try? JSONEncoder().encode(box) { d.set(data, forKey: key) }
    }
    private static func all(_ d: UserDefaults) -> [String: DYHistoryGate] {
        d.data(forKey: key).flatMap { try? JSONDecoder().decode([String: DYHistoryGate].self, from: $0) } ?? [:]
    }
}

/// 一次同步怎么走：最多几页，中途哪里停。网络、账号都由外面给，方便测
@MainActor
struct DYHistoryPull {
    enum Result: Equatable { case notYet, done(Int), limited, failed, discarded }
    var session: @MainActor () async -> String?
    var account: @MainActor () -> String?
    var online: @MainActor () -> Bool
    var page: @MainActor (String) async -> DYHistoryGate.Reply
    var mark: @MainActor (String) -> Bool
    var now: @MainActor () -> Date = { Date() }
    var defaults = UserDefaults.standard
    var log: DYCheckLog

    func run(first: Bool) async -> Result {
        // 没网、没登录：请求根本没发，不算试过
        guard online(), let uid = account(), !uid.isEmpty, let me = await session(), account() == uid else { return .notYet }
        var gate = DYHistoryGate.load(uid, defaults)
        guard let kind = gate.allows(now()) else { return .notYet }
        gate.begin(now())
        DYHistoryGate.store(gate, uid, defaults)
        log.add(.history, "history/read", kind == .probe ? .probe : .started, now: now())
        var cursor = "0", added = 0, http = 200
        for _ in 0..<(kind == .probe || !first ? 1 : DYHistoryGate.firstPages) {
            let reply = await page(cursor)
            guard account() == uid, await session() == me else {
                log.add(.history, "history/read", .discarded, now: now())
                return .discarded
            }
            switch reply {
            case .limited(let h, let c):
                gate.limited(now())
                DYHistoryGate.store(gate, uid, defaults)
                log.add(.history, "history/read", http: h, code: c, .paused, now: now())
                return .limited
            case .failed(let h, let c):
                log.add(.history, "history/read", http: h, code: c, .failed, now: now())
                return .failed
            case .page(let items, let next, let more, let h):
                http = h
                for a in items where mark(a.id) { added += 1 }
                guard more, next != cursor else { cursor = ""; break }
                cursor = next
            }
            if cursor.isEmpty { break }
        }
        gate.succeeded()
        DYHistoryGate.store(gate, uid, defaults)
        log.add(.history, "history/read", http: http, code: 0, .done, count: added, now: now())
        return .done(added)
    }
}
