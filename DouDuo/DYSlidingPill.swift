import SwiftUI
import UIKit

/// 底栏的选中胶囊。动画交给系统的渲染进程跑：切到「消息」「我」时主线程要排一整页内容，
/// SwiftUI 自己的动画会跟着停住，等页面排完才动；图层动画点下去就走，不受影响。
@MainActor
final class DYSlidingPillModel {
    fileprivate weak var view: DYSlidingPillView?
    /// 马上滑过去，并且立刻提交，不等这一轮界面刷新
    func slide(to slot: Int) {
        guard let view else { return }
        view.move(to: slot, animated: true)
        CATransaction.flush()
    }
}

struct DYSlidingPill: UIViewRepresentable {
    let model: DYSlidingPillModel
    let slot: Int
    let slots: Int
    let color: UIColor

    func makeUIView(context: Context) -> DYSlidingPillView {
        let v = DYSlidingPillView(slot: slot, slots: slots)
        v.color = color
        model.view = v
        return v
    }

    func updateUIView(_ v: DYSlidingPillView, context: Context) {
        model.view = v
        v.color = color
        v.move(to: slot, animated: true)
    }
}

final class DYSlidingPillView: UIView {
    private let pill = CALayer()
    private var slot: Int
    private let slots: Int
    var color: UIColor = .clear { didSet { paint() } }

    init(slot: Int, slots: Int) {
        self.slot = slot
        self.slots = max(1, slots)
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        layer.addSublayer(pill)
    }
    required init?(coder: NSCoder) { fatalError() }

    /// 第几格的中心
    static func center(slot: Int, slots: Int, width: CGFloat) -> CGFloat {
        guard slots > 0 else { return 0 }
        return width / CGFloat(slots) * (CGFloat(slot) + 0.5)
    }

    private func paint() {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        pill.backgroundColor = color.cgColor
        CATransaction.commit()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let size = CGSize(width: bounds.width / CGFloat(slots), height: bounds.height)
        guard pill.bounds.size != size || pill.position.y != bounds.midY else { return }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        pill.removeAnimation(forKey: "slide")
        pill.bounds = CGRect(origin: .zero, size: size)
        pill.cornerRadius = size.height / 2
        pill.position = CGPoint(x: Self.center(slot: slot, slots: slots, width: bounds.width), y: bounds.midY)
        CATransaction.commit()
    }

    func move(to next: Int, animated: Bool) {
        guard next != slot, (0..<slots).contains(next) else { return }
        slot = next
        guard bounds.width > 0 else { return }
        let to = Self.center(slot: next, slots: slots, width: bounds.width)
        // 还在滑就从现在看到的位置接着走
        let from = pill.presentation()?.position.x ?? pill.position.x
        CATransaction.begin(); CATransaction.setDisableActions(true)
        pill.position.x = to
        CATransaction.commit()
        guard animated, !UIAccessibility.isReduceMotionEnabled else { return }
        let slide = CASpringAnimation(perceptualDuration: 0.3, bounce: 0.12)
        slide.keyPath = "position.x"
        slide.fromValue = from
        slide.toValue = to
        slide.duration = slide.settlingDuration
        pill.add(slide, forKey: "slide")
    }
}
