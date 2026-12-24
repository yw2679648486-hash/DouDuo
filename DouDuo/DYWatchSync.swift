import Foundation

/// 关注页、列表播放器（作者主页 / 搜索 / 收藏 / 消息里点开的视频）的观看上报，口径和推荐页一致：
/// 停留 1.5 秒算播放，换条时带上「上一条看完没有」。以前只有推荐页上报，在这些页面看的内容
/// 不进账号的观看历史，推荐也学不到。
@MainActor
final class DYWatchReporter {
    private var lastID: String?
    private var pending: Task<Void, Never>?

    func play(_ item: DYAweme?, previous: DYAweme? = nil, bridge: DouyinBridge) {
        guard let item, item.live == nil, item.id != lastID else { return }
        pending?.cancel()
        lastID = item.id
        // 看过的，推荐里不再重复
        DYSeenHistory.shared.mark(item.id)
        var seen = false
        if let previous, previous.duration > 0, DDNowPlaying.id == previous.id {
            seen = DDNowPlaying.time / previous.duration >= 0.95
        }
        pending = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled else { return }
            self?.pending = nil
            // 单独起一个任务发：请求已经发出去就别跟着划走取消
            Task { await bridge.reportWatch(item, preID: previous?.id, preSeen: seen) }
        }
    }

    /// 离开页面：还没满 1.5 秒的不算看过，下次回来重新计
    func stop() {
        guard let pending else { return }
        pending.cancel()
        self.pending = nil
        lastID = nil
    }
}

/// 把抖音账号的观看历史拉下来，记进本机「看过的」：在官方 App 或网页上看过的，这里的推荐不再重复。
/// 名单按账号分开存（DYSeenHistory），切换账号后各拉各的。
@MainActor
enum DYWatchHistorySync {
    /// 换账号或刚启动时多拉几页，之后定时只补最新一页
    static let firstPages = 3
    static let interval: TimeInterval = 10 * 60
    private static var syncedUID: String?
    private static var lastPull = Date.distantPast
    private static var running = false

    static func pullIfNeeded(_ bridge: DouyinBridge) async {
        guard let uid = DYAccountStore.shared.currentID, !uid.isEmpty, !running else { return }
        let first = uid != syncedUID
        guard first || Date().timeIntervalSince(lastPull) >= interval else { return }
        running = true
        defer { running = false }
        lastPull = Date()
        var cursor = "0", added = 0
        for _ in 0..<(first ? firstPages : 1) {
            // 没拉到就算了：syncedUID 不变，下一轮再试
            guard let page = try? await bridge.myList(.history, cursor: cursor),
                  DYAccountStore.shared.currentID == uid else { return }
            for item in page.items where !DYSeenHistory.shared.contains(item.id) {
                DYSeenHistory.shared.mark(item.id)
                added += 1
            }
            guard page.hasMore, page.cursor != cursor else { break }
            cursor = page.cursor
        }
        syncedUID = uid
        DYLiveModel.log("DDSEEN 账号历史同步 +\(added) total=\(DYSeenHistory.shared.count)")
    }
}
