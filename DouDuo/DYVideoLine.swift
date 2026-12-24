import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// 视频从哪条线路下载（设置 → 清晰度 → 视频线路）。
///
/// 播放地址 /aweme/v1/play/ 会跳转到一台下载节点。不带 aid 参数时抖音不看你在哪，八成分到国内节点；
/// 带上 aid 就按网络位置就近分配。2026-12 在日本实测（同一条视频、同一个文件）：
/// 字节海外节点约 7 MB/s，国内节点约 1.7 MB/s，海外合作节点约 0.5 MB/s。
/// 节点地址带签名，各家签名不通用，不能像 B 站那样直接换域名，只能让抖音重新分配。
enum DYVideoLine: String, CaseIterable, Identifiable, Sendable {
    case auto, overseas, partner, domestic, legacy

    static let key = "douyin_video_line_v1"
    static var current: DYVideoLine {
        UserDefaults.standard.string(forKey: key).flatMap(DYVideoLine.init(rawValue:)) ?? .auto
    }

    var id: String { rawValue }
    var title: String {
        switch self {
        case .auto: "自动（推荐）"
        case .overseas: "海外线路 1（字节节点）"
        case .partner: "海外线路 2（合作节点）"
        case .domestic: "国内线路"
        case .legacy: "抖音随机分配"
        }
    }
    var detail: String {
        switch self {
        case .auto: "按你的网络位置就近分配，太慢时自动换"
        case .overseas: "人在海外时一般最快"
        case .partner: "由 Akamai 等公司提供，线路 1 不好用时再试"
        case .domestic: "人在国内，或开着回国加速时用"
        case .legacy: "以前版本的方式，不指定位置"
        }
    }
    /// 要先问出一个指定的节点才能下；其余两种直接用地址
    var picks: Bool { family != nil }
    private var family: Family? {
        switch self {
        case .overseas: .byte
        case .partner: .partner
        case .domestic: .domestic
        case .auto, .legacy: nil
        }
    }

    // MARK: 节点归类

    enum Family: Sendable { case byte, partner, domestic, unknown }

    static func family(ofHost host: String?) -> Family {
        guard let host = host?.lowercased() else { return .unknown }
        if host.hasSuffix(".zjcdn.com") {
            if host.hasPrefix("v5-hl-") { return .partner }
            return host.contains("-dy-o") ? .byte : .unknown
        }
        if host.hasSuffix(".douyinvod.com") { return .domestic }
        return .unknown
    }

    static func describe(host: String?) -> String {
        switch family(ofHost: host) {
        case .byte: "海外线路 1（字节节点）"
        case .partner: "海外线路 2（合作节点）"
        case .domestic: "国内线路"
        case .unknown: host ?? "还不知道"
        }
    }

    // MARK: 播放地址

    /// 会跳转、可以重新分配节点的播放地址
    static func isRedirect(_ url: URL) -> Bool {
        url.path.hasPrefix("/aweme/v1/play") && url.query?.contains("video_id=") == true
    }

    /// 同一个文件的另一种分配：index 换节点，nearby 按网络位置就近分配。别的参数（签名等）一个字都不动
    static func variant(_ url: URL, index: Int, nearby: Bool) -> URL {
        guard isRedirect(url), var parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              var items = parts.percentEncodedQueryItems else { return url }
        if let at = items.firstIndex(where: { $0.name == "line" }) { items[at].value = String(index) }
        else { items.append(URLQueryItem(name: "line", value: String(index))) }
        if nearby, !items.contains(where: { $0.name == "aid" }) { items.append(URLQueryItem(name: "aid", value: "6383")) }
        parts.percentEncodedQueryItems = items
        return parts.url ?? url
    }

    /// 一组地址按这条线路排好先后；原地址总在里面兜底，不能重新分配的地址原样保留
    func candidates(_ sources: [URL]) -> [URL] {
        var seen = Set<URL>()
        return sources.flatMap { url -> [URL] in
            guard Self.isRedirect(url) else { return [url] }
            func near(_ i: Int) -> URL { Self.variant(url, index: i, nearby: true) }
            return switch self {
            // 1 号多半落在字节节点，0 号多半落在合作节点：合作节点冷门视频很慢，放最后
            case .auto, .overseas: [near(1), url, near(0)]
            case .partner: [near(0), near(1), url]
            case .domestic: [url, Self.variant(url, index: 1, nearby: false), near(1)]
            case .legacy: [url]
            }
        }.filter { seen.insert($0).inserted }
    }

    static func first(_ url: URL) -> URL { current.candidates([url]).first ?? url }

    // MARK: 指定线路

    /// 先问最可能的那个，不对再同时问其余三个
    private var attempts: [[Int]] {
        switch self {
        case .overseas: [[1], [2, 0, 3]]
        case .partner: [[0], [1, 2, 3]]
        case .domestic: [[0], [1, 2, 3]]
        case .auto, .legacy: []
        }
    }

    /// 问出一个属于这条线路的节点地址；这条视频在这条线路上没有就是 nil
    func resolve(_ url: URL, headers: [String: String]) async -> URL? {
        guard let family, Self.isRedirect(url) else { return nil }
        for round in attempts {
            let found = await withTaskGroup(of: URL?.self) { group -> URL? in
                for i in round {
                    let target = Self.variant(url, index: i, nearby: self != .domestic)
                    group.addTask { await DYLineAsker.shared.node(for: target, headers: headers) }
                }
                for await node in group {
                    if let node, Self.family(ofHost: node.host) == family { group.cancelAll(); return node }
                }
                return nil
            }
            if let found { return found }
            if Task.isCancelled { return nil }
        }
        return nil
    }
}

/// 只问「分到哪台节点」，不跟着跳转，也不带登录信息
private final class DYLineAsker: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    static let shared = DYLineAsker()
    private lazy var session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.httpCookieStorage = nil
        c.httpShouldSetCookies = false
        c.urlCache = nil
        c.timeoutIntervalForRequest = 4
        return URLSession(configuration: c, delegate: self, delegateQueue: nil)
    }()
    private let lock = NSLock()

    func node(for url: URL, headers: [String: String]) async -> URL? {
        var r = URLRequest(url: url)
        headers.forEach { r.setValue($1, forHTTPHeaderField: $0) }
        r.setValue("bytes=0-1", forHTTPHeaderField: "Range")
        let s = lock.withLock { session }
        guard let (_, response) = try? await s.data(for: r), let http = response as? HTTPURLResponse,
              (300..<400).contains(http.statusCode), let to = http.value(forHTTPHeaderField: "Location") else { return nil }
        return URL(string: to, relativeTo: url)?.absoluteURL
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
