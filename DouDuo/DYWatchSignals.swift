import Foundation

/// 刚看的这几条表现怎样：看完的、点赞的、看满 30 秒 / 1 分钟的。
/// 抖音网页版每次拉推荐都把这份带上（aweme_pc_rec_raw_data.videoPrefer），服务器据此马上调整后面的内容；
/// 以前这里一直是空的，抖音只知道「放过」，不知道看完了还是划走了。
@MainActor
final class DYWatchSignals {
    static let shared = DYWatchSignals()
    /// 每类最多带多少条，和网页版一样
    nonisolated static let cap = 50

    /// 作品编号和作者编号成对平铺：[作品, 作者, 作品, 作者…]，网页版就是这个格式
    struct Prefer: Equatable {
        var fsn: [String] = [], like: [String] = [], halfMin: [String] = [], min: [String] = []
        var count: Int { (fsn.count + like.count + halfMin.count + min.count) / 2 }

        static func add(_ id: String, _ author: String, to list: inout [String]) {
            guard !id.isEmpty, !author.isEmpty,
                  !stride(from: 0, to: list.count, by: 2).contains(where: { list[$0] == id }) else { return }
            list += [id, author]
            if list.count > DYWatchSignals.cap * 2 { list.removeFirst(2) }
        }

        /// 没发出去的放回来，排在新记的前面
        mutating func putBack(_ old: Prefer) {
            let all: [WritableKeyPath<Prefer, [String]>] = [\.fsn, \.like, \.halfMin, \.min]
            for path in all {
                let newer = self[keyPath: path]
                self[keyPath: path] = old[keyPath: path]
                for i in stride(from: 0, to: newer.count, by: 2) { Self.add(newer[i], newer[i + 1], to: &self[keyPath: path]) }
            }
        }

        func rawData(autoPlay: Bool, muted: Bool, danmaku: Bool) -> String {
            let raw: [String: Any] = [
                "videoPrefer": ["fsn": fsn, "like": like, "halfMin": halfMin, "min": min],
                "is_client": false, "ff_danmaku_status": 1, "danmaku_switch_status": danmaku ? 1 : 0, "is_dash_user": 1,
                "is_auto_play": autoPlay ? 1 : 0, "is_full_screen": 0, "is_full_webscreen": 0, "is_mute": muted ? 1 : 0,
                "is_speed": 1, "is_visible": 1, "related_recommend": 1, "is_xigua_user": 0]
            return (try? JSONSerialization.data(withJSONObject: raw, options: [.sortedKeys])).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
        }
    }

    /// pages：图文翻了几张，视频是 0
    struct Left: Equatable { var finished: Bool; var position: Double; var played = 0.0; var auto = false; var pages = 0 }

    private struct Watch { var author = "", played = 0.0, position = 0.0, finished = false; var auto: Date?; var pages: Set<Int> = [] }
    private var watches: [String: Watch] = [:]
    private(set) var prefer = Prefer()
    /// 这次打开以后推荐一共给过多少条
    private(set) var views = 0

    /// 这条成了当前条
    func enter(_ id: String, author: String?) {
        if watches.count > 8 { watches = [:] }
        watches[id, default: Watch()].author = author ?? ""
    }

    /// 播放器每 0.25 秒报一次位置；拖动、循环回开头、续播跳转都不算看过的时间
    func tick(_ id: String, _ time: Double) {
        guard time.isFinite, time >= 0, var w = watches[id] else { return }
        let step = time - w.position
        if step > 0, step < 1.5 { w.played += step }
        w.position = time
        watches[id] = w
    }

    /// 图文没有进度条：停在哪张、停了多久，由图集每半秒报一次
    func look(_ id: String, _ seconds: Double, page: Int) {
        guard watches[id] != nil else { return }
        watches[id]!.played += seconds
        watches[id]!.pages.insert(page)
    }

    /// 放到结尾（之后循环还是切下一条都算看完）
    func finish(_ id: String) {
        guard watches[id] != nil else { return }
        watches[id]!.finished = true
        Prefer.add(id, watches[id]!.author, to: &prefer.fsn)
    }

    /// 这条到现在看了多久
    func played(_ id: String) -> Double { watches[id]?.played ?? 0 }

    func like(_ id: String, author: String?) { Prefer.add(id, author ?? "", to: &prefer.like) }

    /// 划走了：看满 30 秒 / 1 分钟的记下来。没播过的返回 nil
    func leave(_ id: String, now: Date = Date()) -> Left? {
        guard let w = watches.removeValue(forKey: id) else { return nil }
        // 图文不是「看满 30 秒的视频」，不拿去告诉抖音
        if w.pages.isEmpty, w.played >= 30 { Prefer.add(id, w.author, to: &prefer.halfMin) }
        if w.pages.isEmpty, w.played >= 60 { Prefer.add(id, w.author, to: &prefer.min) }
        return Left(finished: w.finished, position: w.position, played: w.played,
                    auto: w.auto.map { now.timeIntervalSince($0) < 3 } ?? false, pages: w.pages.count)
    }

    /// 播完自动切下一条时先说一声：不是手动划走的。切换没成功、过后又自己划的不算
    func autoNext(_ id: String?, now: Date = Date()) {
        guard let id, watches[id] != nil else { return }
        watches[id]!.auto = now
    }

    /// 拉推荐时取走；没拉到要用 putBack 放回来
    func take() -> Prefer {
        defer { prefer = Prefer() }
        return prefer
    }
    func putBack(_ old: Prefer) { prefer.putBack(old) }
    func received(_ n: Int) { views += n }

    /// 换了账号：上个账号看的不能算到这个账号头上
    func reset() { prefer = Prefer(); views = 0; watches = [:] }
}
