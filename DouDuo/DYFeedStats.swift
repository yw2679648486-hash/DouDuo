import Foundation

/// 推荐里看过的一条：从哪来、猜你多喜欢、实际看得怎样。用来比较两种推荐、调整打分。
/// 字段名短是因为每条都要存。只存本机；不记标题、作者名和作品编号，作者只留一个本机才对得上的代号。
struct DYFeedRow: Codable, Equatable {
    /// 开始记的时间（毫秒），也当编号用：同一条划回来再看，后写的那行算数
    var t: Int
    /// 谁挑的：web 抖音网页 / local 本地推荐
    var e: String
    /// 从哪拿的：web / related / follow / creator
    var o: String
    /// explore 没看过的类型 / retry 以前老划走、再试一次的
    var k: String?
    var c: [String] = []
    var h: [String] = []
    var u = ""
    /// 视频多长、看了多久（秒）、放到过结尾没有
    var d: Double
    var p: Double
    var f: Bool
    /// 和差不多长的视频比，看得算多还是少（-1…1）
    var r: Double?
    /// 看之前猜的喜好分
    var s: Double
    /// like / collect / follow / comment / dislike
    var a: [String] = []
    /// 短视频优先开到几、是不是播完自动切走的（不是手动划）、打分规则第几版
    var m = 0
    var x = false
    var v = 0
}

/// 一组视频加起来怎样
struct DYFeedSummary: Equatable {
    var count = 0
    var finished = 0.0
    /// 3 秒内就划走的
    var skipped = 0.0
    var seconds = 0.0
    /// 点赞、收藏或关注了的
    var loved = 0.0
    var disliked = 0.0

    init(_ rows: [DYFeedRow]) {
        count = rows.count
        guard count > 0 else { return }
        func share(_ test: (DYFeedRow) -> Bool) -> Double { Double(rows.filter(test).count) / Double(rows.count) }
        finished = share { $0.f }
        skipped = share { !$0.f && $0.p < 3 }
        seconds = rows.reduce(0) { $0 + $1.p } / Double(count)
        loved = share { !Set($0.a).isDisjoint(with: ["like", "collect", "follow"]) }
        disliked = share { $0.a.contains("dislike") }
    }

    /// 随便拿一条喜欢的和一条不喜欢的，喜欢的那条分数更高的机会：0.5 = 瞎猜，1 = 全猜对。太少的时候不算
    static func hitRate(_ rows: [DYFeedRow], least: Int = 15) -> Double? {
        let list: [(s: Double, good: Bool)] = rows.compactMap { x in
            if x.a.contains("dislike") { return (x.s, false) }
            if !Set(x.a).isDisjoint(with: ["like", "collect", "follow"]) { return (x.s, true) }
            guard let r = x.r, r != 0 else { return nil }
            return (x.s, r > 0)
        }.sorted { $0.s < $1.s }
        let good = list.filter(\.good).count, bad = list.count - good
        guard good >= least, bad >= least else { return nil }
        var won = 0.0, below = 0, i = 0
        while i < list.count {
            var j = i, g = 0, b = 0
            while j < list.count, list[j].s == list[i].s { if list[j].good { g += 1 } else { b += 1 }; j += 1 }
            won += Double(g) * (Double(below) + Double(b) / 2)
            below += b
            i = j
        }
        return won / Double(good * bad)
    }
}

/// 一行一条往文件后面接，不用每次重写整份；都在后台做，不占刷视频的主线程。
final class DYFeedStatsStore: @unchecked Sendable {
    static let keep = 3000
    static let maxBytes = 2_000_000
    private let queue = DispatchQueue(label: "douduo.feed.stats", qos: .utility)

    func append(_ row: DYFeedRow, to file: URL) {
        queue.async {
            guard var line = try? JSONEncoder().encode(row) else { return }
            line.append(10)
            if let h = try? FileHandle(forWritingTo: file) {
                defer { try? h.close() }
                guard let end = try? h.seekToEnd() else { return }
                try? h.write(contentsOf: line)
                if end > UInt64(Self.maxBytes) { Self.compact(file) }
            } else {
                try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? line.write(to: file, options: .atomic)
            }
        }
    }

    func rows(_ file: URL) async -> [DYFeedRow] {
        await withCheckedContinuation { done in queue.async { done.resume(returning: Self.read(file)) } }
    }

    func clear(_ file: URL) { queue.async { try? FileManager.default.removeItem(at: file) } }

    /// 写一份能发出去的，放在临时文件夹
    func export(_ file: URL, build: String, day: String) async -> URL? {
        await withCheckedContinuation { done in
            queue.async {
                struct Box: Encodable { let build: String; let rows: [DYFeedRow] }
                let out = FileManager.default.temporaryDirectory.appendingPathComponent("推荐统计_\(day).json")
                let rows = Self.read(file)
                guard !rows.isEmpty, let data = try? JSONEncoder().encode(Box(build: build, rows: rows)),
                      (try? data.write(to: out, options: .atomic)) != nil else { return done.resume(returning: nil) }
                done.resume(returning: out)
            }
        }
    }

    /// 坏掉的行（写到一半被关掉）跳过；编号一样的留最后一行；只留最近的
    private static func read(_ file: URL) -> [DYFeedRow] {
        guard let data = try? Data(contentsOf: file) else { return [] }
        let decoder = JSONDecoder()
        var byTime: [Int: DYFeedRow] = [:]
        for line in data.split(separator: 10) {
            if let row = try? decoder.decode(DYFeedRow.self, from: Data(line)) { byTime[row.t] = row }
        }
        return Array(byTime.values.sorted { $0.t < $1.t }.suffix(keep))
    }

    private static func compact(_ file: URL) {
        let encoder = JSONEncoder()
        var out = Data()
        for row in read(file) {
            guard let line = try? encoder.encode(row) else { continue }
            out.append(line)
            out.append(10)
        }
        try? out.write(to: file, options: .atomic)
    }
}
