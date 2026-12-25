import Foundation

/// 开着「自动连播」时，打开评论区后视频怎么走。
enum DYCommentPlayback: String, CaseIterable, Identifiable {
    /// 当前视频一直循环，关掉评论再继续连播
    case loop
    /// 照常连播，评论跟着换成新视频的
    case follow

    static let key = "douyin_comment_playback_v1"
    static let defaultMode = DYCommentPlayback.loop
    static var current: DYCommentPlayback {
        UserDefaults.standard.string(forKey: key).flatMap(DYCommentPlayback.init(rawValue:)) ?? defaultMode
    }

    var id: String { rawValue }
    var title: String {
        switch self {
        case .loop: "循环当前视频"
        case .follow: "连播并换评论"
        }
    }
    var detail: String {
        switch self {
        case .loop: "开着自动连播也先循环这一条，关掉评论再继续"
        case .follow: "播完放下一条，评论跟着换；正在打字或看大图时先不换"
        }
    }

    // 只在主线程读写。只留弱引用：评论面板没了，它的记号自动失效，不会把连播一直卡住
    private struct Weak { weak var value: DYCommentHold? }
    nonisolated(unsafe) private static var holds: [Weak] = []
    fileprivate static func register(_ hold: DYCommentHold) {
        holds.removeAll { $0.value == nil || $0.value === hold }
        holds.append(Weak(value: hold))
    }

    /// 评论区是用户点开的（半折叠下半屏常驻的那种不算）
    static var isOpen: Bool { holds.contains { $0.value?.open == true } }
    /// 现在播完该循环当前这条，不切下一条
    static var holdsCurrent: Bool {
        holds.contains { h in
            guard let h = h.value else { return false }
            return h.busy || (h.open && current == .loop)
        }
    }
}

/// 一个评论面板（或一张正在看的大图）的状态，由视图持有
final class DYCommentHold {
    /// 面板开着
    var open = false { didSet { if open { DYCommentPlayback.register(self) } } }
    /// 正在打字、选图、看大图：哪种模式都先别换视频
    var busy = false { didSet { if busy { DYCommentPlayback.register(self) } } }
}
