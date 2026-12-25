import AVFoundation
import VideoToolbox

/// 正在看的视频实际用的是什么格式、是不是硬件解码（设置 → 清晰度 底下那行小字）
@MainActor
enum DYDecodeInfo {
    private static weak var player: AVPlayer?
    static func note(_ p: AVPlayer) { if player !== p { player = p } }

    static func describe() async -> String? {
        guard let item = player?.currentItem else { return nil }
        for track in item.tracks.compactMap(\.assetTrack) where track.mediaType == .video {
            guard let format = try? await track.load(.formatDescriptions).first else { continue }
            let size = CMVideoFormatDescriptionGetDimensions(format)
            let type = CMFormatDescriptionGetMediaSubType(format)
            let codec: (name: String, type: CMVideoCodecType)
            switch type {
            case kCMVideoCodecType_HEVC, 0x68657631: codec = ("H.265", kCMVideoCodecType_HEVC)   // hvc1 / hev1
            case kCMVideoCodecType_H264, 0x61766333: codec = ("H.264", kCMVideoCodecType_H264)   // avc1 / avc3
            case kCMVideoCodecType_AV1: codec = ("AV1", type)
            default: codec = ("其他格式", type)
            }
            return "\(codec.name) \(min(size.width, size.height))p，" + (VTIsHardwareDecodeSupported(codec.type) ? "硬件解码" : "软件解码")
        }
        return nil
    }
}
