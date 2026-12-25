import SwiftUI

/// 输入条贴着键盘上沿。按键盘在屏幕上的真实位置和自己所在区域的底边来算，
/// 外层有没有给键盘让过位都一样；以前是把键盘高度和底栏让位一起加上去，输入条会悬在半空。
struct DYKeyboardDock: ViewModifier {
    /// 键盘没弹出来时离底边多远
    let rest: CGFloat
    nonisolated static let gap: CGFloat = 8
    @State private var keyboardTop: CGFloat?

    nonisolated static func lift(areaBottom: CGFloat, keyboardTop: CGFloat?, rest: CGFloat) -> CGFloat {
        guard let keyboardTop else { return rest }
        return max(0, areaBottom - keyboardTop) + gap
    }

    func body(content: Content) -> some View {
        GeometryReader { area in
            content
                .padding(.bottom, Self.lift(areaBottom: area.frame(in: .global).maxY, keyboardTop: keyboardTop, rest: rest))
                .frame(width: area.size.width, height: area.size.height, alignment: .bottom)
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { note in
            guard let frame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
            // 收起时系统给的是屏幕下沿以外的位置
            let shown = frame.height > 1 && frame.minY < UIScreen.main.bounds.height - 1
            withAnimation(DYMotion.keyboard) { keyboardTop = shown ? frame.minY : nil }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            withAnimation(DYMotion.keyboard) { keyboardTop = nil }
        }
    }
}
