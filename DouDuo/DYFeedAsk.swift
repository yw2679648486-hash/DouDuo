import Foundation
import Observation

/// 偶尔在两条视频之间放一页，问问刚看的那条怎么样、这类推得多不多。
/// 只在手动划的时候出现（自动连播会跳过），不想答直接划过去；连着不答就隔得更久。
@MainActor @Observable
final class DYFeedAsk {
    static let shared = DYFeedAsk()

    enum Rate: String, CaseIterable, Identifiable {
        case off, rare, more
        static let key = "douyin_feed_ask_v1"
        static let defaultRate = Rate.rare
        static var current: Rate { UserDefaults.standard.string(forKey: key).flatMap(Rate.init(rawValue:)) ?? defaultRate }
        var id: String { rawValue }
        var title: String { self == .off ? "不问" : self == .rare ? "偶尔" : "多一些" }
        /// 隔几条问一次，在这个范围里随机
        var gap: ClosedRange<Int> { self == .more ? 12...25 : 25...50 }
        var detail: String { self == .off ? "推荐里不出现提问" : "每隔 \(gap.lowerBound)～\(gap.upperBound) 条随机问一次，不想答直接划走" }
    }

    struct Answer: Equatable {
        var feel: DYTaste.Action?
        /// -2 太多了 … 0 刚刚好 … 2 多来很多
        var more: Int?
        var isEmpty: Bool { feel == nil && more == nil }
        var isFull: Bool { feel != nil && more != nil }
    }
    nonisolated static let choices: [(step: Int, title: String)] = [(-2, "太多了"), (-1, "有点多"), (0, "刚刚好"), (1, "多来点"), (2, "多来很多")]

    /// 提问页在列表里也是一条，编号是「ask:」加上所问视频的编号
    nonisolated static let prefix = "ask:"
    /// 至少看了这么久才问：刚出来就划走的，本来就知道不喜欢
    nonisolated static let settle = 4.0
    /// 同一类问过以后，隔几天再问
    nonisolated static let sameTypeAfter: TimeInterval = 3 * 86400

    private(set) var answers: [String: Answer] = [:]
    /// 答完离开过的，不能再改
    private(set) var closed: Set<String> = []
    @ObservationIgnored private var subjects: [String: DYAweme] = [:]
    @ObservationIgnored private var shownIDs: Set<String> = []
    @ObservationIgnored private let defaults: UserDefaults
    private static let leftKey = "douyin_feed_ask_left_v1", skipKey = "douyin_feed_ask_skips_v1", typesKey = "douyin_feed_ask_types_v1"

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    /// 还要再看几条才问
    private(set) var left: Int {
        get { defaults.object(forKey: Self.leftKey) as? Int ?? 15 }
        set { defaults.set(newValue, forKey: Self.leftKey) }
    }
    /// 连着几次没答
    private(set) var skips: Int {
        get { defaults.integer(forKey: Self.skipKey) }
        set { defaults.set(newValue, forKey: Self.skipKey) }
    }
    private var askedTypes: [String: Double] {
        get { defaults.dictionary(forKey: Self.typesKey) as? [String: Double] ?? [:] }
        set { defaults.set(newValue, forKey: Self.typesKey) }
    }
    @ObservationIgnored var random: (ClosedRange<Int>) -> Int = { Int.random(in: $0) }
    private func nextGap(_ rate: Rate) -> Int { random(rate.gap) * (1 + min(skips, 2)) }

    /// 换到了新的一条
    func passed(rate: Rate = .current) {
        left = min(left, rate.gap.upperBound * 3) - 1
    }

    /// 刚看的这条适不适合问
    func ready(_ a: DYAweme, rate: Rate = .current, now: Date = Date()) -> Bool {
        guard rate != .off, left <= 0, !a.isAsk, a.live == nil, a.isAd != true, let type = DYTaste.typeKey(a) else { return false }
        return now.timeIntervalSince1970 - (askedTypes[type] ?? 0) > Self.sameTypeAfter
    }

    /// 放进列表的那一页。作者照抄，免得列表里别处取不到作者
    func page(for a: DYAweme) -> DYAweme {
        var page = DYAweme(id: Self.prefix + a.id, desc: "", width: 1080, height: 1920, duration: 0, play: nil, cover: nil, images: [],
                           author: a.author, stats: .init(digg: 0, comment: 0, collect: 0, share: 0), music: "", userDigged: nil, isCollect: nil)
        page.publishedAt = a.publishedAt ?? 1
        if subjects.count > 30 { subjects = subjects.filter { shownIDs.contains($0.key) && !closed.contains($0.key) } }
        subjects[page.id] = a
        return page
    }

    func subject(_ id: String) -> DYAweme? { subjects[id] }

    /// 划到了提问页
    func shown(_ id: String, feed: DYLocalFeed = .shared, rate: Rate = .current, now: Date = Date()) {
        guard let a = subjects[id], shownIDs.insert(id).inserted else { return }
        left = nextGap(rate)
        if let type = DYTaste.typeKey(a) {
            var all = askedTypes.filter { now.timeIntervalSince1970 - $0.value < Self.sameTypeAfter }
            all[type] = now.timeIntervalSince1970
            askedTypes = all
        }
        feed.asked(a)
    }

    func feel(_ id: String, _ action: DYTaste.Action) {
        guard !closed.contains(id) else { return }
        answers[id, default: Answer()].feel = action
    }
    func more(_ id: String, _ step: Int) {
        guard !closed.contains(id) else { return }
        answers[id, default: Answer()].more = step
    }

    /// 离开提问页时才算数，离开前可以改。没答的下次隔久一点
    func leave(_ id: String, feed: DYLocalFeed = .shared, rate: Rate = .current, now: Date = Date()) {
        guard let a = subjects[id], shownIDs.contains(id), !closed.contains(id) else { return }
        guard let answer = answers[id], !answer.isEmpty else {
            skips += 1
            left = nextGap(rate)
            return
        }
        if skips > 0 { skips = 0; left = nextGap(rate) }
        closed.insert(id)
        feed.answered(a, feel: answer.feel, more: answer.more, now: now)
    }
}

extension DYAweme {
    /// 这一页是提问，不是视频
    var isAsk: Bool { id.hasPrefix(DYFeedAsk.prefix) }
}
