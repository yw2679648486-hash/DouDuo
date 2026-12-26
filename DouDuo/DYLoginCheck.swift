import Foundation
import Observation

/// 本机没有抖音登录信息
struct DYNoLogin: LocalizedError {
    var errorDescription: String? { "抖音未登录：请在「我的」中登录后重试" }
}

/// 账号资料接口明确说这次没登录。只是一次回答，还要隔半分钟再核对一次
struct DYSignedOutReply: LocalizedError {
    var errorDescription: String? { "抖音这次说没登录，半分钟后再核对一次；先不用重新登录" }
}

/// 抖音没放行某一个操作（回了 8、2483 或要求验证）。只说明这一次，不代表掉登录
struct DYNotAllowed: LocalizedError {
    let what: String
    init(_ what: String) { self.what = what }
    var errorDescription: String? { "抖音没放行「\(what)」（要求登录或验证）。登录没有动，过一会儿再试" }
}

/// 账号资料接口的回答，只分三种
enum DYProfileReply {
    case user(DYUser, http: Int, code: Int?)
    /// 业务码明确是 8
    case signedOut(http: Int, code: Int)
    /// 超时、断网、5xx、空包、别的业务码
    case unsure(Error, http: Int?, code: Int?)
}

/// 什么时候算「登录真的失效了」：同一份登录、在前台、有网，账号资料接口两次明确说没登录，
/// 而且第二次是隔了 30 秒以上重新发的请求。中间成功过一次、换了账号、登录变了，都从头算。
struct DYLoginJudge {
    enum Answer { case ok, signedOut, unsure }
    static let gap: TimeInterval = 30
    /// 第一次之后这么久还没有第二次，就不拿来凑数了
    static let keep: TimeInterval = 30 * 60
    private(set) var firstAt: Date?
    /// 这份登录已经提示过重新登录
    private(set) var prompted = false
    /// 登录信息只留在内存里比对
    private var session: String?

    mutating func note(_ answer: Answer, before: String?, after: String?, ready: Bool, sentAt: Date, now: Date) -> DYCheckRow.Verdict {
        if after != session { session = after; firstAt = nil; prompted = false }
        guard before == after else { return .discarded }
        switch answer {
        case .ok:
            firstAt = nil
            prompted = false
            return .ok
        case .unsure: return .unsure
        case .signedOut:
            guard after != nil, ready else { return .discarded }
            if prompted { return .expired }
            if let first = firstAt, now.timeIntervalSince(first) <= Self.keep, now >= first {
                guard sentAt.timeIntervalSince(first) >= Self.gap else { return .soon }
                prompted = true
                return .expired
            }
            firstAt = now
            return .first
        }
    }
}

/// 全 App 只有这一处判断登录失没失效：「我的」、评论恢复、登录守护都问它。
/// 不定时轮询：平时谁读了账号资料就顺便用那次的结果，第一次说没登录时才额外补查一次。
@MainActor @Observable
final class DYLoginCheck {
    static let shared = DYLoginCheck()

    enum State: Equatable {
        case unknown, ok, checking, expired, restored
        var title: String {
            switch self {
            case .unknown: "还没核对"
            case .ok: "正常"
            case .checking: "抖音这次说没登录，正在复查"
            case .expired: "已失效，需要重新登录"
            case .restored: "已从本机备份写回，待核验"
            }
        }
    }

    struct Env {
        var session: @MainActor () async -> String?
        /// 在前台而且有网
        var ready: @MainActor () -> Bool
        var now: @MainActor () -> Date = { Date() }
        var wait: @MainActor (TimeInterval) async -> Void = { try? await Task.sleep(for: .seconds($0)) }
        var expired: @MainActor () -> Void
        var log: DYCheckLog
    }
    typealias Ask = @MainActor () async -> DYProfileReply
    /// stale = 这次请求发出以后登录变过，结果谁都不能用
    private typealias Outcome = (reply: DYProfileReply, stale: Bool)

    private(set) var state = State.unknown
    @ObservationIgnored private var judge = DYLoginJudge()
    @ObservationIgnored private var flight: (id: Int, session: String?, task: Task<Outcome, Never>)?
    @ObservationIgnored private var flights = 0
    /// 第几代登录。退出、切号、重新登录、写回备份都加一：登录信息变回一模一样的，也不算同一代
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var recheck: Task<Void, Never>?
    @ObservationIgnored private var restoring: String?
    @ObservationIgnored private var lastSession: String??
    @ObservationIgnored private let given: Env?
    @ObservationIgnored private var env: Env { given ?? Self.live }

    init(env: Env? = nil) { given = env }

    /// 读一次账号资料。同时来读的共用一次请求；谁先走了都不影响别人等结果
    func profile(_ ask: @escaping Ask) async throws -> DYUser {
        for _ in 0..<2 {
            let session = await env.session()
            let result = await join(session, ask).value
            // 等的时候换过账号、登录变过（变回来也算）：那次的结果不要，按现在的登录再问一次
            if result.stale { continue }
            switch result.reply {
            case .user(let u, _, _): return u
            case .unsure(let error, _, _): throw error
            case .signedOut: if session == nil { throw DYNoLogin() } else { throw DYSignedOutReply() }
            }
        }
        throw DYError.bad("登录刚变过，请再试一次")
    }

    private func join(_ session: String?, _ ask: @escaping Ask) -> Task<Outcome, Never> {
        if let flight, flight.session == session { return flight.task }
        flights += 1
        let id = flights, mine = generation, sentAt = env.now(), ready = env.ready()
        let task = Task { @MainActor () -> Outcome in
            let reply = await ask()
            let after = await env.session()
            if flight?.id == id { flight = nil }
            // 上一代的迟到结果：不判断、不改状态，只记一笔
            guard mine == generation else {
                env.log.add(.profile, "profile/self", credential: credential(after), .discarded, now: env.now())
                return (reply, true)
            }
            settle(reply, before: session, after: after, ready: ready && env.ready(), sentAt: sentAt, ask: ask)
            return (reply, session != after)
        }
        flight = (id, session, task)
        return task
    }

    private func settle(_ reply: DYProfileReply, before: String?, after: String?, ready: Bool, sentAt: Date, ask: @escaping Ask) {
        let answer: DYLoginJudge.Answer, http: Int?, code: Int?
        var uid: String?
        switch reply {
        case .user(let u, let h, let c): (answer, http, code, uid) = (.ok, h, c, u.uid)
        case .signedOut(let h, let c): (answer, http, code) = (.signedOut, h, c)
        case .unsure(_, let h, let c): (answer, http, code) = (.unsure, h, c)
        }
        var verdict = judge.note(answer, before: before, after: after, ready: ready, sentAt: sentAt, now: env.now())
        switch verdict {
        case .ok:
            recheck?.cancel()
            recheck = nil
            state = .ok
            // 刚从备份写回来的：读到的是原来那个账号才算恢复了
            if let want = restoring {
                restoring = nil
                verdict = uid == want ? .confirmed : .mismatch
                if verdict == .mismatch { state = .unknown }
            }
        case .first:
            state = .checking
            scheduleRecheck(session: after, ask: ask)
        case .expired:
            let isNew = state != .expired
            state = .expired
            restoring = nil
            if isNew { env.expired() }
        default: break
        }
        env.log.add(.profile, "profile/self", http: http, code: code, credential: credential(after), verdict, now: env.now())
    }

    /// 只补查一次。这期间别处读过资料而且够 30 秒，就用那次的，不再多问
    private func scheduleRecheck(session: String?, ask: @escaping Ask) {
        recheck?.cancel()
        let mine = generation
        recheck = Task { @MainActor in
            await env.wait(DYLoginJudge.gap + 8)
            guard !Task.isCancelled, mine == generation else { return }
            // 有一次还没回来，先等它；那次可能是半分钟以前发的，不能直接当第二次
            if let flight { _ = await flight.task.value }
            guard !Task.isCancelled, mine == generation, judge.firstAt != nil, !judge.prompted else { return }
            if env.ready(), await env.session() == session, !Task.isCancelled, mine == generation { _ = await join(session, ask).value }
            guard !Task.isCancelled, mine == generation else { return }
            // 补查也没问清楚：不再追着问，等下次有人读资料时再说
            if state == .checking { state = .unknown }
            recheck = nil
        }
    }

    /// 正在复查就等它出结果；没有在查的马上返回
    func settled() async -> State {
        if let recheck { await recheck.value }
        return state
    }

    /// 换了账号、退出、重新登录、登录信息变过：以前攒的判断都不要了，还没回来的请求也作废
    func reset() {
        generation += 1
        flight = nil
        recheck?.cancel()
        recheck = nil
        judge = DYLoginJudge()
        restoring = nil
        state = .unknown
    }

    /// 本机登录信息不见了，用备份写了回来：先当成待核验，读一次资料再说
    func restored(account: String?, _ ask: @escaping Ask) async {
        restoring = account
        state = .restored
        env.log.add(.session, "cookie", credential: credential(await env.session()), .restored, now: env.now())
        _ = try? await profile(ask)
    }

    func noteLost(restorable: Bool) {
        env.log.add(.session, "cookie", credential: DYCheckRow.Credential.none, restorable ? .gone : .notRestored, now: env.now())
    }

    /// 和上次看到的比一比，只在内存里
    private func credential(_ now: String?) -> DYCheckRow.Credential {
        defer { lastSession = .some(now) }
        guard let now else { return .none }
        guard case .some(let old?) = lastSession else { return .first }
        return old == now ? .same : .changed
    }
}
