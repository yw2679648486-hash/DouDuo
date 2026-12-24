import Foundation
import SwiftUI

/// 推荐从哪个接口拉。网页版按登录账号推荐，是默认；手机端两项是试验功能，拿不到内容时自动用网页版。
enum DYRecommendSource: String, CaseIterable, Identifiable {
    case web, mobile, mobileAccount
    static let key = "douyin_feed_source_v1"
    static var current: DYRecommendSource {
        UserDefaults.standard.string(forKey: key).flatMap(DYRecommendSource.init(rawValue:)) ?? .web
    }
    var id: String { rawValue }
    var title: String {
        switch self {
        case .web: "网页版"
        case .mobile: "手机端"
        case .mobileAccount: "手机端（带账号）"
        }
    }
    var detail: String {
        switch self {
        case .web: "按登录的账号推荐"
        case .mobile: "试验：抖音 App 的推荐接口，不带账号，不按你的喜好"
        case .mobileAccount: "试验：抖音 App 的推荐接口，带上账号"
        }
    }
}

/// 抖音 App 的推荐接口。没有 App 的设备注册和签名，抖音随时可能不再给内容：
/// 连着拿不到就停十分钟，这段时间直接用网页版，不让每次翻页都多等一次。
@MainActor
enum DYMobileFeed {
    nonisolated static let host = "aweme.snssdk.com"
    nonisolated static let maximumBytes = 6_000_000
    /// 带账号时只带认账号用的这几项，其它网页 cookie 不带
    nonisolated static let accountCookies = ["sessionid", "sessionid_ss", "sid_tt", "sid_guard", "uid_tt", "uid_tt_ss"]
    private static var failures = 0
    private static var pausedUntil = Date.distantPast
    static var paused: Bool { pausedUntil > Date() }

    private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.httpCookieStorage = nil
        c.httpShouldSetCookies = false
        c.urlCache = nil
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        c.timeoutIntervalForRequest = 8
        c.timeoutIntervalForResource = 12
        return URLSession(configuration: c, delegate: DYMobileFeedRedirect(), delegateQueue: nil)
    }()

    nonisolated static func request(cookie: String) -> URLRequest {
        var parts = URLComponents()
        parts.scheme = "https"
        parts.host = host
        parts.path = "/aweme/v1/feed/"
        parts.queryItems = [("aid", "1128"), ("app_name", "aweme"), ("device_platform", "iphone"), ("channel", "App Store"),
                            ("version_code", "320000"), ("os_version", "18.0"), ("type", "0"), ("count", "6"),
                            ("max_cursor", "0"), ("min_cursor", "0"), ("pull_type", "1")]
            .map { URLQueryItem(name: $0.0, value: $0.1) }
        var r = URLRequest(url: parts.url!)
        r.httpShouldHandleCookies = false
        r.setValue("application/json", forHTTPHeaderField: "Accept")
        // 接口按 App 的标识放行，换成浏览器标识会回 2154
        r.setValue("Aweme 32.0.0 rv:320015 (iPhone; iOS 18.0; zh_CN) Cronet", forHTTPHeaderField: "User-Agent")
        if !cookie.isEmpty { r.setValue(cookie, forHTTPHeaderField: "Cookie") }
        return r
    }

    nonisolated static func accountCookie(_ all: [String: String]) -> String {
        accountCookies.compactMap { name in all[name].flatMap { $0.isEmpty ? nil : "\(name)=\($0)" } }.joined(separator: "; ")
    }

    /// 拿到就返回响应原文；停用期、断网、被拦都是 nil
    static func fetch(_ source: DYRecommendSource) async -> String? {
        guard source != .web, !paused else { return nil }
        var cookie = ""
        if source == .mobileAccount { cookie = accountCookie(await DYNativeCookies.load().map) }
        do {
            let (data, response) = try await session.data(for: request(cookie: cookie))
            let status = (response as? HTTPURLResponse)?.statusCode ?? -1
            guard status == 200, (1_000...maximumBytes).contains(data.count) else {
                finish(source, ok: false, note: "http=\(status) bytes=\(data.count)")
                return nil
            }
            return String(decoding: data, as: UTF8.self)
        } catch {
            // 自己取消的（划走、换来源）不算接口失败
            if !Task.isCancelled { finish(source, ok: false, note: "err=\((error as NSError).code)") }
            return nil
        }
    }

    static func finish(_ source: DYRecommendSource, ok: Bool, note: String) {
        DYLiveModel.log("DDMOBILEFEED \(source.rawValue) ok=\(ok) \(note)")
        guard !ok else { failures = 0; return }
        failures += 1
        // 带账号时一次不成就停，别拿登录信息反复试
        guard failures >= (source == .mobileAccount ? 1 : 3) else { return }
        failures = 0
        pausedUntil = Date().addingTimeInterval(600)
    }

    static func resume() { failures = 0; pausedUntil = .distantPast }
}

/// 不跟跳转：登录信息只发给上面那一个地址
private final class DYMobileFeedRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

/// 设置 → 推荐 → 推荐来源
struct DYRecommendSourceRow: View {
    @AppStorage(DYRecommendSource.key) private var source = DYRecommendSource.web
    @State private var confirmsAccount = false

    private var picked: Binding<DYRecommendSource> {
        Binding(get: { source }, set: { next in
            guard next != source else { return }
            if next == .mobileAccount { confirmsAccount = true } else { choose(next) }
        })
    }

    var body: some View {
        DDSettingRow(icon: "sparkles.tv", tint: DDSettingTint.blue, title: "推荐来源",
                     subtitle: source != .web && DYMobileFeed.paused ? "手机端接口暂时没给内容，正在用网页版" : source.detail) {
            Picker("推荐来源", selection: picked) {
                ForEach(DYRecommendSource.allCases) { Text($0.title).tag($0) }
            }
            .labelsHidden()
            .accessibilityIdentifier("settings.feed.source")
        }
        .alert("带上账号请求手机端接口？", isPresented: $confirmsAccount) {
            Button("取消", role: .cancel) {}
            Button("开启") { choose(.mobileAccount) }
        } message: {
            Text("会把本机的抖音登录信息发给抖音手机端服务器（\(DYMobileFeed.host)）。请求不带官方 App 的签名，抖音可能要求验证或重新登录。")
        }
    }

    private func choose(_ next: DYRecommendSource) {
        DYMobileFeed.resume()
        source = next
    }
}
