import SwiftUI

/// Shared by recommendation, following and every works player. These are the
/// existing persisted preferences; moving their controls does not reset them.
@available(iOS 27.1, *)
struct DYVideoOptionsPanel: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme
    @Environment(\.colorScheme) private var scheme
    @AppStorage("douyin_muted_v1") private var muted = false
    @AppStorage(DYVideoFit.preferenceKey) private var autoFit = true
    @AppStorage("douyin_playback_rate_v1") private var playbackRate = 1.0
    @AppStorage("douyin_bg_play_v1") private var backgroundPlay = false
    @AppStorage("douyin_autoplay_v1") private var autoNext = false
    @AppStorage(DYVideoEnhance.upscaleKey) private var upscales = false
    @AppStorage(DYVideoEnhance.interpolateKey) private var interpolates = false
    @State private var listAtTop = true
    @State private var headerHeight: CGFloat = 44
    var onDislike: (() -> Void)?
    var onSendDanmaku: (() -> Void)?
    var onWatchLater: (() -> Void)?
    var onSettings: (() -> Void)?

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Text("视频设置").font(.subheadline.weight(.semibold))
                HStack {
                    Spacer()
                    Button("关闭设置", systemImage: "xmark") { dismiss() }
                        .labelStyle(.iconOnly).frame(width: 44, height: 44).contentShape(Rectangle())
                        .accessibilityIdentifier("douyin.options.close")
                }
            }
            .padding(.horizontal, 12)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { headerHeight = $0 }
            .contentShape(Rectangle())
            .modifier(DYPanelDismissGesture(onClose: { dismiss() }))
            ScrollView {
                VStack(spacing: 12) {
                    HStack(spacing: 0) {
                        if DYVideoFit.showsLabeledControl(on: .classicOptions) {
                            shortcut(DYVideoFit.title, icon: "arrow.up.left.and.arrow.down.right",
                                     selected: autoFit, id: "douyin.options.fit") { autoFit.toggle() }
                        }
                        shortcut("静音", icon: muted ? "speaker.slash" : "speaker.wave.2",
                                 selected: muted, id: "douyin.options.muted") { muted.toggle() }
                        shortcut("听书模式", icon: "headphones",
                                 selected: backgroundPlay, id: "douyin.options.bgplay") { backgroundPlay.toggle() }
                        shortcut("自动连播", icon: "play.square.stack",
                                 selected: autoNext, id: "douyin.options.autonext") { autoNext.toggle() }
                        if let onDislike {
                            shortcut("不感兴趣", icon: "hand.thumbsdown", selected: false,
                                     id: "douyin.dislike") {
                                dismiss()
                                onDislike()
                            }
                        }
                    }
                    .padding(.top, 12)
                    HStack(spacing: 0) {
                        shortcut("超分", icon: "sparkles.tv", selected: upscales,
                                 id: "douyin.options.upscale") { upscales.toggle() }
                        if DYFrameProcessors.interpolationSupported {
                            shortcut("插帧", icon: "film.stack", selected: interpolates,
                                     id: "douyin.options.interpolate") { interpolates.toggle() }
                        }
                    }
                    .padding(.bottom, 12)

                    VStack(spacing: 0) {
                        VStack(alignment: .leading, spacing: 10) {
                            Label("倍速", systemImage: "speedometer")
                                .font(.subheadline.weight(.semibold))
                            HStack(spacing: 6) {
                                ForEach([0.75, 1.0, 1.25, 1.5, 2.0], id: \.self) { rate in
                                    Button {
                                        playbackRate = rate
                                    } label: {
                                        Text(rate.formatted(.number.precision(.fractionLength(0...2))))
                                            .font(.subheadline.weight(abs(playbackRate - rate) < 0.01 ? .semibold : .regular))
                                            .foregroundStyle(Self.ink(on: abs(playbackRate - rate) < 0.01))
                                            .frame(maxWidth: .infinity, minHeight: 44)
                                            .background(Self.fill(on: abs(playbackRate - rate) < 0.01), in: .capsule)
                                            .contentShape(Rectangle())
                                    }
                                    .accessibilityLabel(rate == 1 ? "正常速度" : "\(rate.formatted()) 倍速")
                                    .accessibilityAddTraits(abs(playbackRate - rate) < 0.01 ? .isSelected : [])
                                    .accessibilityIdentifier("douyin.options.rate.\(rate)")
                                }
                            }
                        }
                        .padding(16)
                        if let onSendDanmaku {
                            Divider().padding(.leading, 16)
                            Button("发弹幕", systemImage: "text.bubble") {
                                dismiss()
                                onSendDanmaku()
                            }
                            .padding(.horizontal, 16)
                            .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                            .accessibilityIdentifier("douyin.danmaku.open")
                        }
                        if let onWatchLater {
                            Divider().padding(.leading, 16)
                            Button("稍后再看", systemImage: "clock") {
                                dismiss()
                                onWatchLater()
                            }
                            .padding(.horizontal, 16)
                            .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                            .accessibilityIdentifier("douyin.watchlater.add")
                        }
                        if let onSettings {
                            Divider().padding(.leading, 16)
                            Button("设置", systemImage: "gearshape") {
                                dismiss()
                                onSettings()
                            }
                            .padding(.horizontal, 16)
                            .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                            .accessibilityIdentifier("douyin.options.settings")
                        }
                    }
                    .optionGroup()
                }
                .padding(.horizontal, 16).padding(.top, 4)
                .padding(.bottom, max(16, DYDuoMetrics.windowBottomInset + 4))
                .background {
                    GeometryReader { geometry in
                        Color.clear.preference(key: DYBottomPanelContentHeightKey.self,
                                               value: headerHeight + geometry.size.height)
                    }
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top <= 1 } action: { _, atTop in listAtTop = atTop }
            .modifier(DYPanelDismissGesture(isAtTop: listAtTop, onClose: { dismiss() }))
            .accessibilityIdentifier("douyin.options.list")
        }
        .font(.subheadline)
        .foregroundStyle(.primary)
        .tint(theme.accent.color(for: scheme))
        .buttonStyle(.plain)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("douyin.options.panel")
    }

    private func shortcut(_ title: String, icon: String, selected: Bool,
                          id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Image(systemName: icon).font(.title3)
                    .symbolVariant(selected ? .fill : .none)
                Text(title).font(.caption.weight(selected ? .semibold : .regular)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .foregroundStyle(Self.ink(on: selected))
            .frame(maxWidth: .infinity, minHeight: 64)
            .background(Self.fill(on: selected), in: RoundedRectangle(cornerRadius: 18))
            .padding(.horizontal, 3)
            .contentShape(Rectangle())
        }
        .animation(DYMotion.quick, value: selected)
        .sensoryFeedback(.selection, trigger: selected)
        .accessibilityIdentifier(id)
        .accessibilityValue(selected ? "开启" : "关闭")
    }

    /// 开着的整块反色（深色外观下白底黑字，浅色外观下黑底白字），和关着的一眼分得开
    private static func fill(on: Bool) -> Color { on ? Color(uiColor: .label) : Color(uiColor: .label).opacity(0.08) }
    private static func ink(on: Bool) -> Color { Color(uiColor: on ? .systemBackground : .label) }
}

private extension View {
    func optionGroup() -> some View {
        background(.black.opacity(0.10), in: RoundedRectangle(cornerRadius: 24))
    }
}
