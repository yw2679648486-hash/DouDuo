import Foundation

/// 推荐里看过的一条：从哪来、猜你多喜欢、实际看得怎样。用来比较两种推荐、调整打分。
/// 字段名短是因为每条都要存。只存本机；不记标题、作者名和作品编号，作者只留一个本机才对得上的代号。
struct DYFeedRow: Codable, Equatable {
    /// 开始记的时间（毫秒），也当编号用：同一条划回来再看，后写的那行算数
    var t: Int
    /// 谁挑的：web 抖音网页 / local 本地推荐 / cache 启动缓存 / phone 手机端匿名实验
    var e: String
    /// 从哪拿的：web / related / follow / creator / search（搜来的图文）/ cache（启动时本机缓存的）/ phone（手机端匿名实验）
    var o: String
    /// explore 没看过的类型 / near 相近的类型 / back 好久没推的类型 / retry 以前老划走、再试一次的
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
    /// like / collect / follow / comment / dislike，提问页：asked 问过 / good / soso / bad
    var a: [String] = []
    /// 短视频优先开到几、是不是播完自动切走的（不是手动划）、打分规则第几版
    var m = 0
    var x = false
    var v = 0
    // 172 起多记的，用来查「当时为什么挑中它」；以前的记录里没有
    /// 挑中时各项的分，顺序见 DYFeedStatsStore.notes
    var w: [Double]?
    /// 相关视频：照着哪类视频找来的（old: 开头 = 以前喜欢的）
    var q: String?
    /// 同一小类隔了几条才又出现，-1 = 前三十条里没有
    var g: Int?
    /// 当时候选里每个大类有几条
    var l: [String: Int]?
    /// 看了几次（划回来重看）
    var n: Int?
    /// 点赞数取 log10、发布了几天、竖屏 1 横屏 0
    var y: [Double]?
    /// 自动连播开着没有（x 是这条是不是自动切走的）
    var z: Bool?
    // 173 起
    /// 不感兴趣时选的原因（DYDislikeReason.label），没选是空的
    var b: [String]?
    /// 提问页：这类推得 -2 太多了 … 0 刚刚好 … 2 多来很多
    var j: Int?
    // 174 起
    /// 图文：[看了几张, 一共几张]；视频没有。图文的 c 是 [大类, 归哪种, 另一个标签]
    var i: [Int]?
    // 175 起
    /// 排进列表那一刻的情况；之前的记录没有
    var ks: DYFeedShot?
    /// 本地排序前在该批网页候选中的位置。旧记录没有。
    var webRank: Int?
}

/// 一条推荐排进列表那一刻记下的：等划走再去看设置，可能已经改过了
struct DYFeedShot: Codable, Equatable {
    /// 怎么排进来的
    enum Way: String, Codable {
        /// 按分数正常挑中 / 固定 70% 竖屏时从后备里补的 / 启动时本机缓存的 / 改了设置重排的 / 网页推荐照原序 / 手机端匿名实验
        case pick, spare, cache, remix, web, phone
    }
    var w: Way
    /// 画面：tall 竖 / wide 横 / near 差不多方 / none 不知道尺寸
    var g: String
    /// 原始时长（毫秒），不知道是 0
    var d: Int
    /// 是普通视频（不是图文、广告、直播）
    var n: Bool
    /// 实际加的竖屏短视频分
    var b = 0.0
    /// explore / near / back / retry，正常挑中没有
    var k: String?
    /// 优先竖屏短视频开着没 / 短视频优先几成 / 固定 70% 竖屏 / 横屏时只放横屏正在生效
    var o: Bool
    var m: Int
    var q: Bool
    var l: Bool
    var v: Int

    /// 能拿来比较的普通视频：尺寸、时长都知道
    var usable: Bool { n && g != "none" && d > 0 }
    var isTallShort: Bool { usable && g == "tall" && d <= 90_000 }
}

/// 导出的文件：每条记录 + 当时的设置和喜好，光看文件就能分析
struct DYFeedExport: Encodable {
    var build = ""
    var day = ""
    var tuning = 0
    var notes = DYFeedStatsStore.notes
    var settings: [String: String] = [:]
    /// 各类型的喜好：[长期喜欢多少, 看过几条]
    var taste: [String: [Double]] = [:]
    /// 说过想多看（正）/ 少看（负）的类型
    var wants: [String: Double] = [:]
    /// 记着多少条以前喜欢的，按类型
    var loved: [String: Int] = [:]
    /// 这次打开以后拉了多少、拿到多少
    var session: [String: Int] = [:]
    var rows: [DYFeedRow] = []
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

    /// 种类多不多：每 20 条平均有几种小类、10 条里同一大类最多几条
    static func variety(_ rows: [DYFeedRow]) -> (kinds: Double, most: Int)? {
        guard rows.count >= 20 else { return nil }
        var sum = 0, most = 0
        for i in 0...(rows.count - 20) { sum += Set(rows[i..<(i + 20)].map { $0.c.dropFirst().first ?? $0.c.first ?? "" }).count }
        for i in 0...(rows.count - 10) {
            most = max(most, Dictionary(grouping: rows[i..<(i + 10)].compactMap(\.c.first)) { $0 }.values.map(\.count).max() ?? 0)
        }
        return (Double(sum) / Double(rows.count - 19), most)
    }

    /// 图文按种类分，多的在前
    static func pictures(_ rows: [DYFeedRow]) -> [(name: String, rows: [DYFeedRow])] {
        Dictionary(grouping: rows.filter { $0.i != nil }) { $0.c.dropFirst().first ?? DYPicture.other }
            .map { (name: $0.key, rows: $0.value) }.sorted { ($1.rows.count, $0.name) < ($0.rows.count, $1.name) }
    }

    /// 提问页问了几次、答了几次，各选项几次
    struct Asked: Equatable { var asked = 0, answered = 0, good = 0, soso = 0, bad = 0, less = 0, right = 0, more = 0 }
    static func asked(_ rows: [DYFeedRow]) -> Asked {
        var out = Asked()
        for x in rows where x.a.contains("asked") {
            out.asked += 1
            let felt = !Set(x.a).isDisjoint(with: ["good", "soso", "bad"])
            if felt || x.j != nil { out.answered += 1 }
            if x.a.contains("good") { out.good += 1 }
            if x.a.contains("soso") { out.soso += 1 }
            if x.a.contains("bad") { out.bad += 1 }
            if let j = x.j { if j < 0 { out.less += 1 } else if j > 0 { out.more += 1 } else { out.right += 1 } }
        }
        return out
    }

    /// 不感兴趣都是因为什么，多的在前
    static func reasons(_ rows: [DYFeedRow]) -> [(name: String, count: Int)] {
        var n: [String: Int] = [:]
        for x in rows where x.a.contains("dislike") {
            let picked = x.b ?? []
            for label in picked.isEmpty ? ["没说原因"] : picked { n[picked.isEmpty ? label : DYDislikeReason.name(label), default: 0] += 1 }
        }
        return n.map { (name: $0.key, count: $0.value) }.sorted { ($1.count, $0.name) < ($0.count, $1.name) }
    }

    /// 「优先竖屏短视频」开和关比一比。只比本地推荐里正常挑中、真看过、尺寸和时长都知道的普通视频；其余分开放
    struct Compared: Equatable {
        var off: [DYFeedRow] = [], on: [DYFeedRow] = []
        /// 70% 竖屏后备、启动缓存、改设置重排的
        var spare: [DYFeedRow] = [], cache: [DYFeedRow] = [], remix: [DYFeedRow] = []
        /// 正常挑中，但是图文、广告、直播，或者尺寸、时长不全
        var other = 0
    }
    static func compared(_ rows: [DYFeedRow]) -> Compared {
        var out = Compared()
        for x in rows {
            guard let s = x.ks, x.p > 0 || x.a.contains("dislike") else { continue }
            switch s.w {
            case .pick: if !s.usable { out.other += 1 } else if s.o { out.on.append(x) } else { out.off.append(x) }
            case .spare: out.spare.append(x)
            case .cache: out.cache.append(x)
            case .remix: out.remix.append(x)
            case .web, .phone: break
            }
        }
        return out
    }
    /// 竖屏短视频占几成
    static func tallShort(_ rows: [DYFeedRow]) -> Double? {
        let list = rows.compactMap(\.ks).filter(\.usable)
        return list.isEmpty ? nil : Double(list.filter(\.isTallShort).count) / Double(list.count)
    }

    /// 随便拿一条喜欢的和一条不喜欢的，喜欢的那条分数更高的机会：0.5 = 瞎猜，1 = 全猜对。太少的时候不算
    static func hitRate(_ rows: [DYFeedRow], least: Int = 15) -> Double? {
        let list: [(s: Double, good: Bool)] = rows.compactMap { x in
            let acts = Set(x.a)
            // 亲口说的最算数
            if acts.contains("good") { return (x.s, true) }
            if !acts.isDisjoint(with: ["dislike", "bad"]) { return (x.s, false) }
            if !acts.isDisjoint(with: ["like", "collect", "follow"]) { return (x.s, true) }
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
    static let maxBytes = 5_000_000
    static let notes = [
        "t": "时间毫秒", "e": "web 抖音网页 / local 本地推荐 / cache 启动缓存 / phone 手机端匿名实验", "o": "来源 web/related/follow/creator/search/cache/phone",
        "ks": "排进列表那一刻：w 方式 pick 正常挑中/spare 70% 竖屏后备/cache 启动缓存/remix 改设置重排/web 网页原序/phone 手机端匿名；g 画面 tall 竖/wide 横/near 近方/none 未知；d 时长毫秒；n 普通视频；b 实际加的竖屏短视频分；k 探索类别；o 优先竖屏短视频；m 短视频优先几成；q 固定 70% 竖屏；l 横屏限定；v 规则版本。没有 ks 的是 174 以前的，画面方向和时长只能估个大概",
         "i": "图文：看了几张, 共几张；这时 c 是大类, 归哪种, 另一个标签", "webRank": "本批网页候选原序（从 1 开始）", "k": "control 网页原序对照 / explore 没看过 / near 相近 / back 好久没推 / retry 划走过再试",
        "c": "分类，大到小", "h": "话题", "u": "作者代号", "d": "时长秒", "p": "看了几秒", "f": "放到过结尾", "r": "和差不多长的比看得多还是少 -1…1", "s": "看之前猜的喜好分",
        "a": "动作；asked 问过，good/soso/bad 是回答", "b": "不感兴趣的原因", "j": "这类推得 -2 太多 … 0 刚好 … 2 想多看很多", "m": "短视频优先几成", "x": "自动连播切走的", "v": "打分规则第几版", "w": "挑中时的分：喜好, 质量, 长短, 好久没出现, 相近, 重复扣分", "q": "相关视频照着哪类找的，old 开头是以前喜欢的",
        "g": "同小类隔了几条，-1 三十条内没有", "l": "当时候选里各大类几条", "n": "看了几次", "y": "点赞 log10, 发布天数, 竖屏", "z": "自动连播开着"]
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
    func export(_ file: URL, _ box: DYFeedExport) async -> URL? {
        await withCheckedContinuation { done in
            queue.async {
                let out = FileManager.default.temporaryDirectory.appendingPathComponent("推荐统计_\(box.day).json")
                var box = box
                box.rows = Self.read(file)
                guard !box.rows.isEmpty, let data = try? JSONEncoder().encode(box),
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
