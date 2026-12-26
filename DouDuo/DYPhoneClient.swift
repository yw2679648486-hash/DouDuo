import Foundation

/// 手机端匿名实验唯一的出口：写死一个公开地址，单独的会话，不存 Cookie、不存缓存、不带任何登录信息和设备编号，如实写自己是第三方。
final class DYPhoneClient: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    static let shared = DYPhoneClient()
    static let host = "aweme.snssdk.com"
    static let address = "https://aweme.snssdk.com/aweme/v1/feed/?count=6"
    static let maximumBytes = 4_000_000

    @MainActor static var online: Bool { !DYOfflineDownloads.shared.isOffline }

    private lazy var session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = 8
        configuration.timeoutIntervalForResource = 12
        configuration.waitsForConnectivity = false
        return URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
    }()

    static func request() -> URLRequest {
        var r = URLRequest(url: URL(string: address)!)
        r.httpShouldHandleCookies = false
        r.setValue("DouDuo/\(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "3") (iOS; third-party client)", forHTTPHeaderField: "User-Agent")
        r.setValue("application/json", forHTTPHeaderField: "Accept")
        return r
    }

    /// 没连上、内容太大、被带去别处都算没拿到（http 是负数）
    func page() async -> (http: Int, body: Data) {
        do {
            let (data, response) = try await session.data(for: Self.request())
            guard let http = response as? HTTPURLResponse, http.url?.host == Self.host else { return (-2, Data()) }
            guard data.count <= Self.maximumBytes else { return (-3, Data()) }
            return (http.statusCode, data)
        } catch { return (-1, Data()) }
    }

    /// 只准在同一个地址里跳
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? {
        request.url?.host == Self.host && request.url?.scheme == "https" ? request : nil
    }
}
