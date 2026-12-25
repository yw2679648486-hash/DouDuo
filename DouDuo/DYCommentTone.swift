import SwiftUI

/// 评论区用什么铺底（做法同「视频背景」）。选了固定颜色时，文字深浅跟着底色走，不看系统外观。
enum DYCommentTone: String, CaseIterable, Identifiable {
    case glass, blur, dim, gray, black, white
    static let key = "douyin_comment_tone_v1"
    static let defaultTone = DYCommentTone.glass
    static var current: DYCommentTone {
        UserDefaults.standard.string(forKey: key).flatMap(DYCommentTone.init(rawValue:)) ?? defaultTone
    }

    var id: String { rawValue }
    var title: String {
        switch self {
        case .glass: "毛玻璃"
        case .blur: "封面模糊"
        case .dim: "封面模糊（暗）"
        case .gray: "深灰"
        case .black: "纯黑"
        case .white: "白色"
        }
    }
    /// 要用到封面图（预热时顺手算好）
    var usesCover: Bool { self == .blur || self == .dim }
    /// 文字该用深色还是浅色外观；nil = 跟随 App 外观
    var scheme: ColorScheme? {
        switch self {
        case .glass: nil
        case .white: .light
        case .blur, .dim, .gray, .black: .dark
        }
    }
    /// 上面压着小字，封面要比「视频背景」同名那档更暗，白色封面也看得清
    static let blurStrength: Double = 0.55
    static let dimStrength: Double = 0.3
    /// 长按菜单浮起来的那一块用的实色
    var solid: Color {
        switch self {
        case .white: .white
        case .black: .black
        case .glass, .blur, .dim, .gray: DYLetterboxFill.gray
        }
    }
}

/// 评论面板的底。毛玻璃由面板外框自己画，这里什么都不放
struct DYCommentBackdrop: View {
    let tone: DYCommentTone
    let cover: URL?

    var body: some View {
        switch tone {
        case .glass: Color.clear
        case .blur: DYCoverBackdrop(url: cover, strength: DYCommentTone.blurStrength)
        case .dim: DYCoverBackdrop(url: cover, strength: DYCommentTone.dimStrength)
        case .gray, .black, .white: tone.solid
        }
    }
}

extension View {
    /// 评论长按菜单。系统把浮起来的那块垫成 App 外观的底色，评论区深浅和 App 相反时字会看不见，
    /// 这时自己给一块同色底的预览；其余情况用系统默认的。
    @ViewBuilder
    func dyCommentMenu<Menu: View, Preview: View>(tone: DYCommentTone, appScheme: ColorScheme,
                                                  @ViewBuilder menu: () -> Menu,
                                                  @ViewBuilder preview: () -> Preview) -> some View {
        if let scheme = tone.scheme, scheme != appScheme {
            contextMenu(menuItems: menu) {
                preview().padding(12).background(tone.solid).environment(\.colorScheme, scheme)
            }
        } else {
            contextMenu(menuItems: menu)
        }
    }
}
