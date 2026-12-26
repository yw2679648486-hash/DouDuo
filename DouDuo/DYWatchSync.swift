import Foundation
import Observation

/// 关注页、列表播放器（作者主页 / 搜索 / 收藏 / 消息里点开的视频）的观看上报，口径和推荐页一致：
/// 停留 1.5 秒算播放，换条时带上「上一条看完没有」。以前只有推荐页上报，在这些页面看的内容
/// 不进账号的观看历史，推荐也学不到。
@MainActor
final class DYWatchReporter {
    private var lastID: String?
    private var current: DYAweme?
    private weak var bridge: DouyinBridge?
    private var pending: Task<Void, Never>?

    func play(_ item: DYAweme?, previous: DYAweme? = nil, bridge: DouyinBridge) {
        guard let item, item.live == nil else { return }
        DYWatchSignals.shared.enter(item.id, author: item.isTrial ? nil : item.author.uid)
        current = item
        self.bridge = bridge
        guard item.id != lastID else { return }
        pending?.cancel()
        lastID = item.id
        // 看过的，推荐里不再重复
        DYSeenHistory.shared.mark(item.id)
        let seen = bridge.leftVideo(previous)
        pending = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled else { return }
            self?.pending = nil
            // 单独起一个任务发：请求已经发出去就别跟着划走取消
            Task { await bridge.reportWatch(item, preID: previous?.isTrial == true ? nil : previous?.id, preSeen: seen) }
        }
    }

    /// 离开页面：这条照样结算；还没满 1.5 秒的不算看过，下次回来重新计
    func stop() {
        _ = bridge?.leftVideo(current)
        current = nil
        guard let pending else { return }
        pending.cancel()
        self.pending = nil
        lastID = nil
    }
}

extension DouyinBridge {
    /// 从一条视频离开：返回这条算不算看完（≥95%，或者放到过结尾）
    func leftVideo(_ item: DYAweme?, feed: Bool = false) -> Bool {
        guard let item, item.live == nil, let left = DYWatchSignals.shared.leave(item.id) else { return false }
        // 图文：每张都正常看过才算看完
        let looked = item.isPicture && DYPicture.part(seconds: left.played, seen: left.pages, total: item.images.count) >= 0.9
        let done = left.finished || looked || (item.duration > 0 && left.position / item.duration >= 0.95)
        DYLocalFeed.shared.watched(item, played: left.played, finished: left.finished || looked, auto: left.auto, pages: max(left.pages, 1), feed: feed)
        // 本地相关候选也排除仅跳到末尾的记录。不上报额外事件，不改变服务器看到的完成标记。
        let enough = item.isPicture || (item.duration > 0 && left.played / item.duration >= 0.8)
        if done && enough && DYLocalFeed.shared.canSuggestRelated(item, auto: left.auto) { DYShortMix.shared.interest(item, strong: false, auto: left.auto) }
        return done
    }
}

/// 观看情况有没有传到抖音：设置 → 推荐那行小字里能看到
@MainActor @Observable
final class DYWatchReportStatus {
    static let shared = DYWatchReportStatus()
    private(set) var sent = 0
    private(set) var failed = 0
    private(set) var why = ""

    func note(_ problem: String?) {
        guard let problem else { sent += 1; return }
        failed += 1
        why = problem
        DYLiveModel.log("DDWATCH fail \(problem)")
    }
    var text: String {
        if failed > sent { return "观看情况没传上去（\(why)）" }
        return sent > 0 ? "本次已把 \(sent) 条观看告诉抖音" : ""
    }

    /// 手机端推荐已去掉：它要把登录信息发给手机端接口，抖音过几分钟就会作废这次登录。
    /// 选过它的回到网页版，当时存的设备编号也删掉。
    static func dropMobileFeed(_ d: UserDefaults = .standard) {
        for key in ["douyin_feed_source_v1", "douyin_mobile_device_v1"] { d.removeObject(forKey: key) }
    }

    /// 接口回答 → 哪里没成功；都成功是 nil
    nonisolated static func problem(_ data: Data?) -> String? {
        guard let data, let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return "没连上" }
        for (key, name) in [("stats", "播放"), ("history", "历史")] {
            guard let pair = root[key] as? [Any], let http = pair.first as? Int, http != 0 else { continue }
            if http == -10 { return "\(name)签名还没准备好" }
            let code = pair.count > 1 ? pair[1] as? Int : nil
            if http != 200 || code != 0 { return "\(name) \(http)/\(code.map(String.init) ?? "空")" }
        }
        return nil
    }
}

/// 把抖音账号的观看历史拉下来，记进本机「看过的」：在官方 App 或网页上看过的，这里的推荐不再重复。
/// 名单按账号分开存（DYSeenHistory），切换账号后各拉各的。
/// 多久一次、要验证时怎么停见 DYHistoryGate。
@MainActor
enum DYWatchHistorySync {
    /// 本次打开后成功过的账号：之后只补最新一页
    private static var syncedUID: String?
    private static var running = false

    static func pullIfNeeded(_ bridge: DouyinBridge) async {
        guard let uid = DYAccountStore.shared.currentID, !uid.isEmpty, !running else { return }
        running = true
        defer { running = false }
        let result = await DYHistoryPull(
            session: { await DYLoginState.sessionValue() },
            account: { DYAccountStore.shared.currentID },
            online: { !DYOfflineDownloads.shared.isOffline },
            page: { await bridge.historyPage($0) },
            mark: { id in
                guard !DYSeenHistory.shared.contains(id) else { return false }
                DYSeenHistory.shared.mark(id)
                return true
            },
            log: .shared).run(first: uid != syncedUID)
        guard case .done(let added) = result else { return }
        syncedUID = uid
        DYLiveModel.log("DDSEEN 账号历史同步 +\(added) total=\(DYSeenHistory.shared.count)")
    }

    /// 用户做完了验证，或者重新登录了：停着的可以恢复，但照样要满 10 分钟
    static func lift() { lift(DYAccountStore.shared.currentID) }

    static func lift(_ uid: String?) {
        guard let uid, !uid.isEmpty else { return }
        var gate = DYHistoryGate.load(uid)
        guard gate.paused != nil else { return }
        gate.succeeded()
        DYHistoryGate.store(gate, uid)
        DYCheckLog.shared.add(.history, "history/read", .lifted)
    }
}
