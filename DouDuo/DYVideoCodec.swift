import Foundation

/// 首选解码格式（设置 → 清晰度 → 解码格式）。抖音同一条视频常常 H.265、H.264 都给，按这里挑。
/// 用的是系统播放器，两种都走硬件解码，没有「软解」可选。
enum DYVideoCodec: String, CaseIterable, Identifiable, Sendable {
    case auto, hevc, avc

    static let key = "douyin_video_codec_v1"
    static var current: DYVideoCodec {
        UserDefaults.standard.string(forKey: key).flatMap(DYVideoCodec.init(rawValue:)) ?? .auto
    }

    var id: String { rawValue }
    var title: String {
        switch self {
        case .auto: "自动"
        case .hevc: "H.265"
        case .avc: "H.264"
        }
    }
    var detail: String {
        switch self {
        case .auto: "用最清晰的一档，不限格式"
        case .hevc: "同样清晰度更省流量"
        case .avc: "兼容性最好，最高往往只有 540p 或 720p"
        }
    }

    /// 一档清晰度：url 是默认挑的那个文件，avc / hevc 是这一档里各自格式的文件
    typealias Gear = (res: Int, url: String, avc: String?, hevc: String?)

    /// 挑一档。nil = 用视频默认地址。这条视频没有想要的格式时，照「自动」来，不会放不了。
    /// target 是选定的清晰度，nil = 有多清晰用多清晰。
    func choose(_ gears: [Gear], target: Int?) -> (res: Int, url: String, tag: String)? {
        let mine: [(res: Int, url: String, tag: String)] = gears.compactMap { g in
            guard let url = self == .avc ? g.avc : self == .hevc ? g.hevc : nil else { return nil }
            // 和默认挑的是同一个文件：共用一份缓存
            return (g.res, url, url == g.url ? "" : "-" + rawValue)
        }
        let list = mine.isEmpty ? gears.map { (res: $0.res, url: $0.url, tag: "") } : mine
        guard let wanted = target ?? (mine.isEmpty ? nil : .max),
              let res = DYStreamPlan.pickResolution(list.map(\.res), target: wanted) else { return nil }
        return list.first { $0.res == res }
    }
}
