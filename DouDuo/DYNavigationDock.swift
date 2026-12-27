import SwiftUI
import UIKit

/// Declaration order is also the system vertical tab bar's order.
enum DYMainTab: String, CaseIterable, Hashable {
    /// 当前大页的持久化键（重启恢复要和代码状态一致）
    static let storageKey = "duoduomain_tab_v1"
    case mine = "我的", messages = "消息", home = "首页"
}

/// Reject Home reselection at the native tab controller, before the system
/// can scroll the feed to the top. Keep SwiftUI's delegate for other events.
/// 单击已选中的「首页」什么都不做（不让系统把推荐流拉回首条）；**双击**（0.4 秒内连点两下）= 刷新视频。
struct DYHomeReselectionGuard: UIViewControllerRepresentable {
    var onDoubleTap: () -> Void = {}
    func makeUIViewController(context: Context) -> Controller { Controller() }
    func updateUIViewController(_ controller: Controller, context: Context) {
        controller.onDoubleTap = onDoubleTap
        controller.install()
    }

    static func dismantleUIViewController(_ controller: Controller, coordinator: ()) {
        controller.uninstall()
    }

    final class Controller: UIViewController, UITabBarControllerDelegate {
        private weak var installedOn: UITabBarController?
        var onDoubleTap: () -> Void = {}
        private var lastReselect: CFTimeInterval = 0
        static let doubleTapWindow: CFTimeInterval = 0.4
        private nonisolated(unsafe) weak var previousDelegate: (any UITabBarControllerDelegate)?

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            install()
        }

        override func didMove(toParent parent: UIViewController?) {
            super.didMove(toParent: parent)
            if parent == nil { uninstall() }
            else { install() }
        }

        func install() {
            guard let tabs = tabBarController else { return }
            if installedOn !== tabs { uninstall() }
            guard tabs.delegate !== self else { return }
            previousDelegate = tabs.delegate
            installedOn = tabs
            tabs.delegate = self
        }

        func uninstall() {
            if let installedOn, installedOn.delegate === self {
                installedOn.delegate = previousDelegate
            }
            installedOn = nil
            previousDelegate = nil
        }

        func tabBarController(_ controller: UITabBarController, shouldSelectTab tab: UITab) -> Bool {
            if tab === controller.selectedTab && tab.title == DYMainTab.home.rawValue { return rejectHomeReselection() }
            return previousDelegate?.tabBarController?(controller, shouldSelectTab: tab) ?? true
        }

        func tabBarController(_ controller: UITabBarController, shouldSelect viewController: UIViewController) -> Bool {
            if viewController === controller.selectedViewController &&
                viewController.tabBarItem.title == DYMainTab.home.rawValue { return rejectHomeReselection() }
            return previousDelegate?.tabBarController?(controller, shouldSelect: viewController) ?? true
        }

        private func rejectHomeReselection() -> Bool {
            let now = CACurrentMediaTime()
            if now - lastReselect <= Self.doubleTapWindow {
                lastReselect = 0
                DYLiveModel.log("DDDOCK Home double tap → refresh")
                onDoubleTap()
            } else {
                lastReselect = now
                DYLiveModel.log("DDDOCK ignored Home reselection")
            }
            return false
        }

        override nonisolated func responds(to selector: Selector!) -> Bool {
            super.responds(to: selector) || previousDelegate?.responds(to: selector) == true
        }

        override nonisolated func forwardingTarget(for selector: Selector!) -> Any? {
            if let previousDelegate, previousDelegate.responds(to: selector) { return previousDelegate }
            return super.forwardingTarget(for: selector)
        }
    }
}

/// Let the system compress tabs before video actions when its shared vertical
/// column runs out of room. The expanded selector remains a native TabView.
struct DYSystemTabBar: ViewModifier {
    var hidden = false
    var owner: DYMainTab? = nil
    /// 内容自己铺到了屏幕最底（外面忽略了底部安全区）：要按底栏离屏幕底边的整段高度让位
    var fillsBottomSafeArea = false
    @AppStorage(DDChromeMode.key) private var mode = DDChromeMode.classic.rawValue
    @ViewBuilder func body(content: Content) -> some View {
        if DDChromeMode.isClassic(mode) {
            content.toolbarVisibility(.hidden, for: .tabBar)
                .dyDisableVerticalToolbar()
                .toolbarBackgroundVisibility(.hidden, for: .bottomBar)
                .safeAreaPadding(.bottom, hidden || owner == nil || owner == .home && DDChromeMode.isConcept(mode) ? 0
                    : fillsBottomSafeArea ? DYFloatingBar.top + 8 : DYFloatingBar.reserve)
                .onChange(of: hidden, initial: true) { _, h in
                    if let owner { DYClassicBarState.shared.set(owner, hidden: h) }
                }
        } else { content }
    }
}

@MainActor @Observable
final class DYClassicBarState {
    static let shared = DYClassicBarState()
    private(set) var hidden: Set<DYMainTab> = []
    var immersive = false
    func set(_ tab: DYMainTab, hidden h: Bool) {
        if h { hidden.insert(tab) } else { hidden.remove(tab) }
    }
}

/// 经典模式悬浮上栏 / 下栏的尺寸
enum DYFloatingBar {
    static let height: CGFloat = 52
    /// 底栏离屏幕物理底边的距离（让开系统的横条）
    static let bottomGap: CGFloat = 20
    /// 底栏上沿离屏幕物理底边的距离
    static var top: CGFloat { height + bottomGap }
    /// 页面内容在底部安全区之上再让出的高度
    static let reserve: CGFloat = 50
    static let maxWidth: CGFloat = 420
    static let headerHeight: CGFloat = 44
    /// 上下栏一起调的不透明度（设置 → 界面）
    static let opacityKey = "douyin_bars_opacity_v1"
    static let opacityRange: ClosedRange<Double> = 0.2...1
}

@MainActor @Observable
final class DYPlaybackVisibility {
    static let shared = DYPlaybackVisibility()
    private(set) var paused = false
    @ObservationIgnored private var owner: UUID?
    func report(_ id: UUID, active: Bool, userPaused: Bool) {
        if active {
            owner = id
            if paused != userPaused { paused = userPaused }
        } else if owner == id {
            owner = nil
            if paused { paused = false }
        }
    }
}

@MainActor @Observable
final class DYImmersiveState {
    static let shared = DYImmersiveState()
    var on = false
    /// 点进去的视频（作者主页、搜索、分享）自己的沉浸开关
    var listOn = false
    /// 开着的点进去的播放页（后开的在后面）：双指手势只归最上面那层，首页不跟着响应
    var listPages: [UUID] = []
}

struct DYImmersiveExitButton: View {
    let tint: Color
    /// 视频页播放时淡出；推荐流里的直播卡没有暂停态，要一直显示，否则退不出沉浸
    var hidesWhilePlaying = true
    let action: () -> Void
    @Environment(\.appTheme) private var theme
    var body: some View {
        Button(action: action) {
            Image(systemName: "arrow.down.right.and.arrow.up.left")
                .font(.system(size: theme.media.moreGlyphSize * 0.8, weight: .semibold, design: .rounded))
                .foregroundStyle(tint)
                .frame(width: DYRailCapsule.width, height: DYRailCapsule.width)
                .contentShape(Circle())
                .ddMediaGlassCircle()
                .modifier(DYHiddenWhilePlaying(enabled: hidesWhilePlaying))
                .frame(width: DYRailCapsule.columnWidth)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("退出沉浸")
        .accessibilityIdentifier("douyin.immersive.exit")
    }
}

struct DYHiddenWhilePlaying: ViewModifier {
    let enabled: Bool
    func body(content: Content) -> some View {
        let hidden = enabled && !DYPlaybackVisibility.shared.paused
        content
            .opacity(hidden ? 0 : 1)
            .animation(DYMotion.fade, value: hidden)
            .background(Color.clear.contentShape(Rectangle()))
            .contentShape(Rectangle())
    }
}

/// 悬浮上下栏的玻璃底，按「上下栏不透明度」整块变淡。100% 时就是系统玻璃原样，点击由里面的按钮接。
/// 调淡以后按钮不一定接得住点击，会点到后面的视频（165–177 低于 100% 时就是这样），
/// 所以上面再盖一层透明的点击层，按位置算点的是第几格。
struct DYBarGlass<S: Shape>: ViewModifier {
    let shape: S
    /// 横着平均分成几格
    var slots = 1
    /// (第几格, 这一格在屏幕上的位置)
    let onTap: (Int, CGRect) -> Void
    @AppStorage(DYFloatingBar.opacityKey) private var stored = 1.0
    private var opacity: Double { min(1, max(DYFloatingBar.opacityRange.lowerBound, stored)) }

    func body(content: Content) -> some View {
        content
            .glassEffect(.regular.interactive(), in: shape)
            .opacity(opacity)
            .overlay {
                if opacity < 0.995 { DYBarTapLayer(slots: slots, onTap: onTap).accessibilityHidden(true) }
            }
    }
}

/// 透明的点击层：自己是一个真正的 UIView，盖在视频手势上面，点击一定先到它这里
private struct DYBarTapLayer: UIViewRepresentable {
    let slots: Int
    let onTap: (Int, CGRect) -> Void
    func makeUIView(context: Context) -> DYBarTapView {
        let v = DYBarTapView()
        updateUIView(v, context: context)
        return v
    }
    func updateUIView(_ v: DYBarTapView, context: Context) {
        v.slots = slots
        v.onTap = onTap
    }
}

private final class DYBarTapView: UIView {
    var slots = 1
    var onTap: (Int, CGRect) -> Void = { _, _ in }

    override init(frame: CGRect) {
        super.init(frame: frame)
        accessibilityElementsHidden = true
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped)))
    }
    required init?(coder: NSCoder) { fatalError() }

    @objc private func tapped(_ g: UITapGestureRecognizer) {
        let width = bounds.width / CGFloat(max(1, slots))
        guard width > 0 else { return }
        let slot = min(slots - 1, max(0, Int(g.location(in: self).x / width)))
        onTap(slot, convert(CGRect(x: CGFloat(slot) * width, y: 0, width: width, height: bounds.height), to: nil))
    }
}

/// 悬浮在页面上的玻璃底栏：首页 / 更多 / 隐藏界面 / 消息 / 我。
/// 隐藏界面（沉浸）时整条收起，只剩一颗退出键，播放中跟着淡出。
struct DYClassicBottomBar: View {
    let tab: DYMainTab
    let unread: Int
    let immersive: Bool
    /// 推荐正在刷新 / 现在这个频道再点「首页」能不能刷新
    let refreshing: Bool
    let refreshable: Bool
    let onSelect: (DYMainTab) -> Void
    let onImmersive: () -> Void
    /// 「更多」弹概念同款对话框（DYMoreBubble）
    let moreItems: () -> [DYConceptMoreItem]
    @Environment(\.appTheme) private var theme
    @Environment(\.colorScheme) private var scheme
    /// 点下去先滑过去的那一格；页面真正换好后清掉
    @State private var tapped: DYMainTab?
    @State private var pill = DYSlidingPillModel()

    /// 再点「首页」刷新时，文字换成转圈的弯箭头：至少转一小会儿，还没刷完就接着转
    @State private var refreshTaps = 0
    @State private var holdsArrow = false
    @State private var tappedRefresh = false
    private var spinning: Bool { holdsArrow || (tappedRefresh && refreshing) }

    private var shown: DYMainTab { tapped ?? tab }
    private var overVideo: Bool { tab == .home }
    private var ink: Color { overVideo ? .white : Color.primary }

    var body: some View {
        Group {
            if immersive {
                immersiveButton
                    .frame(width: DYFloatingBar.height, height: DYFloatingBar.height)
                    .modifier(DYBarGlass(shape: .circle) { _, _ in onImmersive() })
                    .modifier(DYHiddenWhilePlaying(enabled: true))
                    // 播放时退出键看不见，但这块位置照样能点着退出
                    .overlay { DYBarTapLayer(slots: 1) { _, _ in onImmersive() }.accessibilityHidden(true) }
            } else {
                HStack(spacing: 0) {
                    item("首页", .home)
                    DYMoreBubbleButton(items: moreItems) {
                        label("更多", selected: false)
                    }
                    immersiveButton
                    item("消息", .messages, badge: unread)
                    item("我", .mine)
                }
                .background {
                    DYSlidingPill(model: pill, slot: Self.slot(shown), slots: 5,
                                  color: overVideo || scheme == .dark ? UIColor(white: 1, alpha: 0.2) : UIColor(white: 0, alpha: 0.1))
                }
                .padding(4)
                .frame(maxWidth: DYFloatingBar.maxWidth)
                .frame(height: DYFloatingBar.height)
                .modifier(DYBarGlass(shape: .capsule, slots: 5, onTap: tapSlot))
            }
        }
        // 盖在视频上时玻璃保持暗色，其他页跟 App 外观走
        .environment(\.colorScheme, overVideo ? .dark : scheme)
        .padding(.horizontal, 20)
        .frame(maxWidth: .infinity)
        .animation(DYMotion.fade, value: immersive)
        .animation(DYMotion.select, value: shown)
        .animation(DYMotion.quick, value: spinning)
        .task(id: refreshTaps) {
            guard refreshTaps > 0 else { return }
            try? await Task.sleep(for: .seconds(0.7))
            if !Task.isCancelled { holdsArrow = false }
        }
        .onChange(of: spinning) { _, on in if !on { tappedRefresh = false } }
        .onChange(of: tab) { _, now in if tapped == now { tapped = nil } }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("douyin.bottomBar")
    }

    /// 从左数第几格：首页 / 更多 / 隐藏界面 / 消息 / 我
    private static func slot(_ tab: DYMainTab) -> Int {
        switch tab {
        case .home: 0
        case .messages: 3
        case .mine: 4
        }
    }

    /// 栏调淡时由点击层报上来：点的是第几格
    private func tapSlot(_ slot: Int, _ frame: CGRect) {
        switch slot {
        case 0: select(.home)
        case 1: DYMoreBubble.toggle(anchor: frame, items: moreItems)
        case 2: onImmersive()
        case 3: select(.messages)
        default: select(.mine)
        }
    }

    /// 换页要排一整页内容，会占住主线程。先让滑块动起来、文字亮起来，隔一帧再换页
    private func select(_ target: DYMainTab) {
        guard target != shown else {
            // 已经在这一页又点了一次（首页 = 刷新）；还在换过来的路上就不算
            guard tapped == nil else { return }
            if target == .home, refreshable {
                holdsArrow = true
                tappedRefresh = true
                refreshTaps += 1
            }
            onSelect(target)
            return
        }
        pill.slide(to: Self.slot(target))
        tapped = target
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) {
            // 连着点了两格，只换到最后点的那一格
            guard tapped == target else { return }
            if target == tab { tapped = nil } else { onSelect(target) }
        }
    }

    private func label(_ title: String, selected: Bool, spinning: Bool = false) -> some View {
        Text(title)
            .font(.system(size: 16, weight: selected ? .semibold : .medium))
            .foregroundStyle(ink.opacity(selected ? 1 : 0.78))
            .lineLimit(1).minimumScaleFactor(0.8)
            .opacity(spinning ? 0 : 1)
            .overlay {
                if spinning {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(ink)
                        .symbolEffect(.rotate, options: .repeat(.continuous).speed(1.6), isActive: true)
                        .transition(.opacity.combined(with: .scale(scale: 0.6)))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
    }

    private func item(_ title: String, _ target: DYMainTab, badge: Int = 0) -> some View {
        Button { select(target) } label: {
            label(title, selected: shown == target, spinning: target == .home && spinning)
                .overlay {
                    if badge > 0 {
                        Text(badge > 99 ? "99+" : String(badge))
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 5)
                            .frame(minWidth: 17, minHeight: 17)
                            .background(Capsule().fill(theme.status.danger.color(for: scheme)))
                            .fixedSize()
                            .offset(x: 20, y: -11)
                    }
                }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("douyin.tab.\(target)")
        .accessibilityValue(target == .home && spinning ? "正在刷新" : shown == target ? "已选择" : "")
    }

    private var immersiveButton: some View {
        Button(action: onImmersive) {
            Image(systemName: immersive ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(ink.opacity(immersive ? 0.85 : 0.9))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(immersive ? "退出沉浸" : "沉浸模式")
        .accessibilityIdentifier("douyin.immersive")
    }
}

/// The current video supplies its existing controls and callbacks; moving
/// these views into the toolbar must not create another player or data model.
struct DYActiveVideoActionsKey: PreferenceKey {
    static var defaultValue: DYVideoToolbarActions? { nil }

    static func reduce(value: inout DYVideoToolbarActions?, nextValue: () -> DYVideoToolbarActions?) {
        if let next = nextValue() { value = next }
    }
}

struct DYVideoToolbarActions {
    let avatarImage: UIImage?
    let authorName: String
    let onAuthor: () -> Void
    let follow: AnyView?
    /// 屏蔽了的按钮为 nil（设置 → 右侧按钮）
    var showsAuthor = true
    var authorOpacity: Double = 1
    let like: AnyView?
    let comments: AnyView?
    let collect: AnyView?
    let share: AnyView?
    /// 当前视频的长按加速；图集没有播放器，为 nil。
    var boost: DYBoostControl? = nil
}

struct DYNativeVideoActions: View {
    @Environment(\.dyVerticalEdge) private var verticalEdge
    @Environment(\.dyStacksLandscapeComments) private var stacksLandscapeComments
    @Environment(\.dyHingeClosed) private var hingeClosed
    let actions: DYVideoToolbarActions?
    let isClean: Bool
    let onToggleClean: () -> Void
    var onBack: (() -> Void)? = nil
    var backIdentifier = "douyin.list.back"
    @State private var anchorFrame: CGRect = .zero
    @State private var windowHeight: CGFloat = 0

    // Start with the capsule's natural size. A Live Activity can push the
    // primary controls down far enough that the usual empty spacing no longer fits.
    private var railHeight: CGFloat { 262 }
    private var availableBelowControls: CGFloat { max(0, windowHeight - anchorFrame.maxY) }
    private var standaloneBottomClearance: CGFloat {
        guard onBack != nil, !anchorFrame.isEmpty else { return 0 }
        return min(60, max(0, availableBelowControls - railHeight - 70))
    }
    private var slotHeight: CGFloat {
        let minimum = railHeight + standaloneBottomClearance
        guard !anchorFrame.isEmpty else { return minimum }
        let preferred = (availableBelowControls - 112 + standaloneBottomClearance).rounded(.down)
        let dockClearance: CGFloat = onBack == nil ? 90 : 66
        return max(minimum, min(preferred, availableBelowControls - dockClearance))
    }

    private var cleanButton: some View {
        Button(action: { if actions?.boost?.blocksTap != true { onToggleClean() } }) {
            Image(systemName: isClean ? "eye" : "eye.slash")
                .font(.title3)
                .foregroundStyle(.white)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(isClean ? "退出清屏" : "清屏")
        .accessibilityIdentifier("douyin.cleanScreen")
        .modifier(DYHoldBoostArea(control: actions?.boost))
    }

    private func backButton(_ onBack: @escaping () -> Void) -> some View {
        Button("返回", systemImage: "chevron.backward", action: { if actions?.boost?.blocksTap != true { onBack() } })
            .labelStyle(.iconOnly)
            .foregroundStyle(.white)
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
            .accessibilityIdentifier(backIdentifier)
            .modifier(DYHoldBoostArea(control: actions?.boost))
    }

    private func standaloneControls(_ onBack: @escaping () -> Void) -> some View {
        VStack(spacing: 4) {
            backButton(onBack)
        }
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            if verticalEdge == nil, let onBack {
                standaloneControls(onBack)
                    .buttonStyle(.plain)
                    .glassEffect(.regular, in: .capsule)
                    .padding(.leading, 8)
                    .padding(.top, 8)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else {
                Color.clear.frame(width: 0, height: 0).allowsHitTesting(false)
            }
        }
        .toolbar {
            // SDK 27 把 ToolbarContent.hidden(_:) 标成了 iOS 不可用。
            // 直接不生成这一项，而不是留一个空内容的 ToolbarItem 占槽位（后者会让右边控件整体错位）。
            if onBack != nil, verticalEdge != nil {
                ToolbarItem(placement: .primaryAction) {
                    Group {
                        if let onBack { standaloneControls(onBack) }
                        else { cleanButton }
                    }
                    .background(DYToolbarFrameReader { frame, height in
                        withTransaction(Transaction(animation: nil)) {
                            anchorFrame = frame
                            windowHeight = height
                        }
                    })
                }
                .dyVerticalItem()
            }

            // The stable controls anchor is independent of this group's size.
            // A new item identity invalidates the native cached fitting size.
            if verticalEdge != nil, let actions, !isClean {
                ToolbarItem(id: "video-actions-\(Int(slotHeight))-\(Int(standaloneBottomClearance))", placement: .bottomBar) {
                    VStack(spacing: 4) {
                        if actions.showsAuthor {
                            DYAuthorAvatarControl(image: actions.avatarImage, name: actions.authorName,
                                                  onAuthor: actions.onAuthor, follow: actions.follow)
                                .opacity(actions.authorOpacity)
                        }
                        if let like = actions.like { like }
                        if let comments = actions.comments { comments }
                        if let collect = actions.collect { collect }
                        if let share = actions.share { share }
                    }
                    .padding(.vertical, 5)
                    .themeShadow(.mediaLabel)
                    .environment(\.colorScheme, .dark)
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("douyin.video.actions")
                    .padding(.bottom, standaloneBottomClearance)
                    .frame(height: slotHeight, alignment: .bottom)
                    .modifier(DYHoldBoostArea(control: actions.boost))
                }
                .sharedBackgroundVisibility(.hidden)
                .dyVerticalItem()
            }
        }
        // Retain the last measured slot across navigation and sheets.
    }
}

/// Keep the same avatar footprint before and after following, so changing
/// relationship state cannot resize the native toolbar or its collapsed tabs.
struct DYAuthorAvatarControl: View {
    let image: UIImage?
    let name: String
    let onAuthor: () -> Void
    let follow: AnyView?

    var body: some View {
        ZStack(alignment: .top) {
            Button(action: onAuthor) {
                Group {
                    if let image { Image(uiImage: image).renderingMode(.original) }
                    else { Image(systemName: "person.crop.circle").font(.title) }
                }
                .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("作者，" + name)
            .accessibilityIdentifier("douyin.author.avatar")
            if let follow {
                follow.frame(maxHeight: .infinity, alignment: .bottom)
            }
        }
        .frame(width: 44, height: 52)
    }
}

/// Measure our own toolbar host in window coordinates. SwiftUI's `.global`
/// space inside a toolbar is local to its separate hosting view.
private struct DYToolbarFrameReader: UIViewRepresentable {
    let onChange: (CGRect, CGFloat) -> Void
    func makeUIView(context: Context) -> FrameView {
        let view = FrameView()
        view.isUserInteractionEnabled = false
        view.onChange = onChange
        return view
    }
    func updateUIView(_ view: FrameView, context: Context) {
        view.onChange = onChange
    }

    final class FrameView: UIView {
        var onChange: ((CGRect, CGFloat) -> Void)?
        private var lastFrame: CGRect = .zero
        private var lastHeight: CGFloat = 0
        private var candidateFrame: CGRect = .zero
        private var displayLink: CADisplayLink?
        private lazy var observer = FrameObserver(view: self)

        override func didMoveToWindow() {
            super.didMoveToWindow()
            displayLink?.invalidate()
            displayLink = nil
            guard window != nil else { return }
            let link = CADisplayLink(target: observer, selector: #selector(FrameObserver.sample))
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 5, maximum: 10, preferred: 5)
            link.add(to: .main, forMode: .common)
            displayLink = link
        }
        deinit { displayLink?.invalidate() }

        // A native toolbar can move its host without laying out our child.
        // Sample only this view's public window rectangle and publish changes
        // after it settles, not the intermediate frames of navigation animation.
        fileprivate func reportFrame() {
            guard let window else { return }
            let frame = convert(bounds, to: window)
            guard !frame.isEmpty, frame.minY >= 0, frame.maxY < window.bounds.height else { return }
            guard frame == candidateFrame else { candidateFrame = frame; return }
            let height = window.bounds.height
            guard frame != lastFrame || height != lastHeight else { return }
            lastFrame = frame
            lastHeight = height
            DispatchQueue.main.async { [weak self] in self?.onChange?(frame, height) }
        }
    }

    private final class FrameObserver {
        weak var view: FrameView?
        init(view: FrameView) { self.view = view }
        @objc func sample() { view?.reportFrame() }
    }
}

/// Shared author status mark. Classic hides followed badges at its call site.
struct DYAuthorFollowMark: View {
    @Environment(\.appTheme) private var theme
    @Environment(\.colorScheme) private var scheme
    let followed: Bool
    var busy = false
    var diameter: CGFloat = 14
    var symbolSize: CGFloat = 8
    var body: some View {
        ZStack {
            Circle().fill(followed ? theme.status.success.color(for: scheme) : theme.status.danger.color(for: scheme))
            if !busy { Image(systemName: followed ? "checkmark" : "plus")
                .font(.system(size: symbolSize, weight: .heavy)).foregroundStyle(.white) }
        }
        .frame(width: diameter, height: diameter)
        .overlay(Circle().stroke(.black.opacity(0.35), lineWidth: 0.5))
        // Flatten the solid badge before the native toolbar applies its glass
        // foreground treatment. The red fill must remain opaque over video.
        .drawingGroup()
        .overlay {
            if busy { ProgressView().controlSize(.mini).tint(.white) }
        }
    }
}

struct DYClassicBottomBarHost: View {
    let tab: DYMainTab
    let unread: Int
    let immersive: Bool
    let refreshing: Bool
    let refreshable: Bool
    let onSelect: (DYMainTab) -> Void
    let onImmersive: () -> Void
    let moreItems: () -> [DYConceptMoreItem]
    var body: some View {
        GeometryReader { g in
            DYClassicBottomBar(tab: tab, unread: unread, immersive: immersive, refreshing: refreshing, refreshable: refreshable, onSelect: onSelect,
                               onImmersive: onImmersive, moreItems: moreItems)
                .padding(.leading, g.safeAreaInsets.leading)
                .frame(width: g.size.width + g.safeAreaInsets.leading + g.safeAreaInsets.trailing)
                .offset(x: -g.safeAreaInsets.leading)
                .frame(maxHeight: .infinity, alignment: .bottom)
        }
        .frame(height: DYFloatingBar.height)
        .padding(.bottom, DYFloatingBar.bottomGap)
        // 键盘弹出时底栏留在原位，不跟着顶上来
        .ignoresSafeArea([.container, .keyboard], edges: .bottom)
    }
}
