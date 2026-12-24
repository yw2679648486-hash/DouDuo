import SwiftUI

/// 全软件共用的动画。都用弹簧：动到一半又被打断（连点、快速开关）时会接着当前速度走，
/// 不像固定时长的曲线那样先顿一下再重新起步。计算量和原来一样。
enum DYMotion {
    /// 按下、小范围显隐
    static let quick: Animation = .smooth(duration: 0.18)
    /// 淡入淡出
    static let fade: Animation = .smooth(duration: 0.24)
    /// 评论、作者页、侧栏这类大块面板
    static let panel: Animation = .smooth(duration: 0.36)
    /// 选中胶囊滑过去、展开收起
    static let select: Animation = .snappy(duration: 0.28)
    /// 冒出来的东西：爱心、更多面板、轻提示
    static let pop: Animation = .spring(duration: 0.34, bounce: 0.26)
    /// 收起来
    static let leave: Animation = .smooth(duration: 0.2)
    /// 和系统键盘同一条弹簧，输入栏贴着键盘走，不会一前一后
    static let keyboard: Animation = .interpolatingSpring(mass: 3, stiffness: 1000, damping: 500)

    /// 松手收尾：接着手指的速度
    static func settle(_ c: DYSettleCurve) -> Animation {
        .timingCurve(1.0 / 3, c.slope / 3, 2.0 / 3, 1, duration: c.duration)
    }
}

/// 左右切频道时跟手的进度。单独放一个对象：手指每动一下只重画位移，不用把整个首页重算一遍
@MainActor @Observable final class DYChannelSlide {
    /// 相对内容宽度，负值推向下一频道
    private(set) var fraction: CGFloat = 0
    private(set) var pastHalf = false
    func move(to f: CGFloat) {
        fraction = f
        let past = abs(f) > 0.5
        if past != pastHalf { pastHalf = past }
    }
}

struct DYChannelOffset: ViewModifier {
    let slide: DYChannelSlide
    /// 排在当前频道右边第几个（左边为负）
    let step: Int
    let width: CGFloat
    func body(content: Content) -> some View { content.offset(x: (slide.fraction + CGFloat(step)) * width) }
}
