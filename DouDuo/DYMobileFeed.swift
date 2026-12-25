import Foundation
import SwiftUI

/// 推荐从哪个接口拉：网页版（默认），或者抖音手机端。都按登录的账号推荐；手机端拿不到内容时自动用网页版。
enum DYRecommendSource: String, CaseIterable, Identifiable {
    case web
    /// 存的名字沿用「带账号」那一档；以前「不带账号」的选项已去掉，选过它的回到网页版
    case mobile = "mobileAccount"
    static let key = "douyin_feed_source_v1"
    static var current: DYRecommendSource {
        UserDefaults.standard.string(forKey: key).flatMap(DYRecommendSource.init(rawValue:)) ?? .web
    }
    var id: String { rawValue }
    var title: String {
        switch self {
        case .web: "网页版"
        case .mobile: "手机端"
        }
    }
    var detail: String {
        switch self {
        case .web: "和电脑网页版抖音一样的推荐"
        case .mobile: "和抖音 App 同一个推荐接口"
        }
    }
}

/// 设置里那一行小字：手机端推荐现在到底有没有在用
@MainActor @Observable
final class DYMobileFeedStatus {
    static let shared = DYMobileFeedStatus()
    var text = ""
}

/// 抖音 App 的推荐接口。没有 App 的设备注册和签名，抖音随时可能不再给内容：
/// 被拒绝就停十分钟，这段时间直接用网页版，不让每次翻页都多等一次。
@MainActor
enum DYMobileFeed {
    nonisolated static let host = "aweme.snssdk.com"
    nonisolated static let maximumBytes = 6_000_000
    /// 只带认账号用的这几项，其它网页 cookie 不带
    nonisolated static let accountCookies = ["sessionid", "sessionid_ss", "sid_tt", "sid_guard", "uid_tt", "uid_tt_ss"]
    /// 响应头里写着这一页是谁给的：hottest_id 是谁都一样的热门池，不是推荐
    nonisolated static let hotPool = "hottest_id"

    enum Problem: Equatable {
        case noLogin, notRecognized, unconfirmed, hotPool, refused(String), network, repeats
        var text: String {
            switch self {
            case .noLogin: "登录抖音后才能用，正在用网页版"
            case .notRecognized: "手机端没认出这个账号，正在用网页版"
            case .unconfirmed: "没能确认手机端认出账号，正在用网页版"
            case .hotPool: "手机端只给热门内容，正在用网页版"
            case .refused(let why): "手机端没给内容（\(why)），正在用网页版"
            case .network: "连不上手机端，正在用网页版"
            case .repeats: "手机端一直给重复内容，正在用网页版"
            }
        }
        /// 连着几次才停。被明确拒绝的一次就停，别拿登录信息反复试；断网、重复的多给两次机会
        var strikes: Int {
            switch self {
            case .network, .repeats: 3
            case .unconfirmed: 2
            default: 1
            }
        }
    }

    private static var failures = 0
    private static var pausedUntil = Date.distantPast
    /// 停用和「认不认得出」都只对当时那个登录有效，换了账号重新来
    private static var account = ""
    private static var recognized: Bool?
    private static var checked = false
    private static var pages = 0
    /// 最近给过的，用来认出重复内容
    private static var recent: [String] = []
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

    /// 安卓端的参数。同一个接口按 iPhone 的参数请求，只会拿到热门池；按安卓的才走推荐。
    /// 网络类型、机型、屏幕不写全就只给一档 540p。
    nonisolated static let device: [(String, String)] = [
        ("aid", "1128"), ("app_name", "aweme"), ("device_platform", "android"), ("channel", "xiaomi"),
        ("version_code", "320001"), ("version_name", "32.0.1"), ("manifest_version_code", "320001"), ("update_version_code", "32009900"),
        ("os_version", "14"), ("os_api", "34"), ("device_type", "Pixel 8"), ("device_brand", "google"), ("language", "zh"),
        ("resolution", "1080*2400"), ("dpi", "420"), ("ac", "wifi"), ("app_type", "normal"), ("ssmix", "a")]

    /// 这台手机固定用一个编号。以前不带，手机端就不知道给过你什么，翻来覆去推同一批热门：
    /// 实测不带编号 8 页 47 条里只有 21 条不同，带上以后 48 条全不同。
    /// 有抖音网页版发的编号（webid）就用它，没有再自己定一个；定了就不再变。
    nonisolated static let deviceKey = "douyin_mobile_device_v1"
    nonisolated static func deviceID(webid: String?, _ d: UserDefaults = .standard) -> String {
        func valid(_ s: String?) -> String? { s.flatMap { (15...20).contains($0.count) && $0.allSatisfy { ("0"..."9").contains($0) } ? $0 : nil } }
        if let saved = valid(d.string(forKey: deviceKey)) { return saved }
        let id = valid(webid) ?? String(Int64.random(in: 7_200_000_000_000_000_000...7_599_999_999_999_999_999))
        d.set(id, forKey: deviceKey)
        return id
    }

    nonisolated static func request(_ path: String, _ extra: [(String, String)] = [], cookie: String) -> URLRequest {
        var parts = URLComponents()
        parts.scheme = "https"
        parts.host = host
        parts.path = path
        parts.queryItems = (device + extra).map { URLQueryItem(name: $0.0, value: $0.1) }
        var r = URLRequest(url: parts.url!)
        r.httpShouldHandleCookies = false
        r.setValue("application/json", forHTTPHeaderField: "Accept")
        // 标识要和上面的参数对得上，换成 iPhone 或浏览器的都拿不到
        r.setValue("com.ss.android.ugc.aweme/320001 (Linux; U; Android 14; zh_CN; Pixel 8; Build/UQ1A; Cronet/TTNetVersion:1)",
                   forHTTPHeaderField: "User-Agent")
        r.setValue(cookie, forHTTPHeaderField: "Cookie")
        return r
    }

    /// pull：0 刚打开，1 用户主动刷新，2 接着往下刷
    nonisolated static func feedRequest(cookie: String, device: String, first: Bool, refresh: Bool = false) -> URLRequest {
        request("/aweme/v1/feed/", [("type", "0"), ("count", "6"), ("max_cursor", "0"), ("min_cursor", "0"),
                                    ("pull_type", first ? "0" : refresh ? "1" : "2"), ("is_cold_start", first ? "1" : "0"), ("device_id", device)], cookie: cookie)
    }

    nonisolated static func accountCookie(_ all: [String: String]) -> String {
        accountCookies.compactMap { name in all[name].flatMap { $0.isEmpty ? nil : "\(name)=\($0)" } }.joined(separator: "; ")
    }

    /// 「我的资料」接口的回答：认出来了 / 没认出来 / 看不出来
    nonisolated static func recognizes(_ data: Data) -> Bool? {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let code = root["status_code"] as? Int else { return nil }
        if code == 8 { return false }
        return code == 0 && root["user"] is [String: Any] ? true : nil
    }

    /// 登录状态接口的回答，「我的资料」看不出来时用它
    nonisolated static func recognizesSession(_ data: Data) -> Bool? {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let info = root["data"] as? [String: Any] else { return nil }
        if let id = info["user_id"] as? NSNumber, id.int64Value > 0 { return true }
        return info["error_code"] as? Int == 13 ? false : nil
    }

    /// 推荐内容里标着「你点过赞 / 你关注了」，说明就是按你的账号给的
    nonisolated static func knowsAccount(_ page: Data) -> Bool {
        [#""user_digged":1"#, #""follow_status":1"#, #""follow_status":2"#].contains { page.range(of: Data($0.utf8)) != nil }
    }

    private static func checkAccount(_ cookie: String, _ device: String) async -> Bool? {
        for (path, read) in [("/aweme/v1/user/profile/self/", recognizes), ("/passport/account/info/v2/", recognizesSession)] {
            guard let (data, response) = try? await session.data(for: request(path, [("device_id", device)], cookie: cookie)),
                  (response as? HTTPURLResponse)?.statusCode == 200, let known = read(data) else { continue }
            return known
        }
        return nil
    }

    /// 一个登录只查一次；没查出来的下次再查
    private static func accountState(_ cookie: String, _ device: String) async -> Bool? {
        if checked { return recognized }
        return await checkAccount(cookie, device)
    }

    /// 换了登录就把旧账号的停用和检查结果丢掉
    private static func adopt(_ cookie: String) {
        guard cookie != account else { return }
        account = cookie
        recognized = nil
        checked = false
        failures = 0
        pausedUntil = .distantPast
        pages = 0
    }

    /// 拿到就返回响应原文；停用期、断网、被拦都是 nil
    static func fetch(refresh: Bool = false) async -> String? {
        let all = await DYNativeCookies.load().map
        let cookie = accountCookie(all), device = deviceID(webid: all["webid"])
        adopt(cookie)
        guard !cookie.isEmpty else { DYMobileFeedStatus.shared.text = Problem.noLogin.text; return nil }
        guard !paused else { return nil }
        // 认账号和拉推荐同时发，不多等一趟
        async let known = accountState(cookie, device)
        do {
            let (data, response) = try await session.data(for: feedRequest(cookie: cookie, device: device, first: pages == 0, refresh: refresh))
            var state = await known
            guard cookie == account else { return nil }
            if state == nil, knowsAccount(data) { state = true }
            recognized = state
            checked = state != nil
            if state == false { fail(.notRecognized); return nil }
            let http = response as? HTTPURLResponse
            guard http?.statusCode == 200, (1_000...maximumBytes).contains(data.count) else {
                fail(.refused("\(http?.statusCode ?? -1)/\(data.count)"))
                return nil
            }
            guard http?.value(forHTTPHeaderField: "Provider") != hotPool else { fail(.hotPool); return nil }
            // 没认出账号时给的是谁都一样的大众内容，不如用网页版的
            guard state == true else { fail(.unconfirmed); return nil }
            pages += 1
            return String(decoding: data, as: UTF8.self)
        } catch {
            // 自己取消的（划走、换来源）不算接口失败
            if !Task.isCancelled { fail(.network) }
            return nil
        }
    }

    /// 这一页里没给过的；全是给过的就算重复
    static func fresh(_ ids: [String]) -> Set<String> {
        let known = Set(recent)
        let new = ids.filter { !known.contains($0) }
        recent = Array((recent + new).suffix(400))
        return Set(new)
    }

    static func succeed(_ note: String) {
        DYLiveModel.log("DDMOBILEFEED ok known=\(recognized.map(String.init) ?? "-") \(note)")
        failures = 0
        DYMobileFeedStatus.shared.text = "正在用手机端推荐，已认出你的账号"
    }

    static func fail(_ problem: Problem) {
        DYLiveModel.log("DDMOBILEFEED fail \(problem)")
        DYMobileFeedStatus.shared.text = problem.text
        failures += 1
        guard failures >= problem.strikes else { return }
        failures = 0
        pausedUntil = Date().addingTimeInterval(600)
    }

    /// 在设置里选了手机端：马上重新试，先告诉用户认不认得出账号
    static func check() async {
        failures = 0
        pausedUntil = .distantPast
        recognized = nil
        checked = false
        pages = 0
        let all = await DYNativeCookies.load().map
        let cookie = accountCookie(all)
        adopt(cookie)
        guard !cookie.isEmpty else { DYMobileFeedStatus.shared.text = Problem.noLogin.text; return }
        DYMobileFeedStatus.shared.text = "正在检查账号…"
        let known = await checkAccount(cookie, deviceID(webid: all["webid"]))
        guard cookie == account else { return }
        recognized = known
        checked = known != nil
        switch known {
        case true?: DYMobileFeedStatus.shared.text = "已认出你的账号，回首页就是手机端推荐"
        case false?: fail(.notRecognized)
        case nil: DYMobileFeedStatus.shared.text = "没能确认账号，回首页会先试手机端"
        }
    }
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
            if next == .mobile { confirmsAccount = true } else { source = next }
        })
    }
    private var subtitle: String {
        let status = DYMobileFeedStatus.shared.text
        let main = source == .web || status.isEmpty ? source.detail : status
        let report = DYWatchReportStatus.shared.text
        return report.isEmpty ? main : main + "\n" + report
    }

    var body: some View {
        DDSettingRow(icon: "sparkles.tv", tint: DDSettingTint.blue, title: "推荐来源", subtitle: subtitle) {
            Picker("推荐来源", selection: picked) {
                ForEach(DYRecommendSource.allCases) { Text($0.title).tag($0) }
            }
            .labelsHidden()
            .accessibilityIdentifier("settings.feed.source")
        }
        .alert("用手机端推荐？", isPresented: $confirmsAccount) {
            Button("取消", role: .cancel) {}
            Button("开启") {
                source = .mobile
                Task { await DYMobileFeed.check() }
            }
        } message: {
            Text("会把本机的抖音登录信息和一个固定的设备编号发给抖音手机端服务器（\(DYMobileFeed.host)）。请求不带官方 App 的签名，抖音可能要求验证或重新登录。")
        }
    }
}
