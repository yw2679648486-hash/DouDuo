import SwiftUI

/// 播放页右侧按钮的显示设置：每颗可以单独屏蔽、单独调不透明度，数量文字可以整体关掉。
/// 存成一行文字：`like:1:80,share:0:100,counts:0`，没写到的按钮用默认值（显示、100%）。
struct DYRailStyle: RawRepresentable, Equatable {
    static let key = "douyin_rail_style_v1"
    static let opacityRange: ClosedRange<Double> = 0.2...1

    enum Button: String, CaseIterable, Identifiable {
        case author, like, comments, collect, share
        var id: String { rawValue }
        var title: String {
            switch self {
            case .author: "作者头像"
            case .like: "点赞"
            case .comments: "评论"
            case .collect: "收藏"
            case .share: "分享"
            }
        }
        /// 没有玻璃底衬着，统一用实心图标
        var icon: String {
            switch self {
            case .author: "person.crop.circle.fill"
            case .like: "heart.fill"
            case .comments: "ellipsis.bubble.fill"
            case .collect: "star.fill"
            case .share: "arrowshape.turn.up.right.fill"
            }
        }
        var accessibilityID: String { self == .author ? "douyin.author.avatar" : "douyin." + rawValue }
    }

    private var hidden: Set<Button> = []
    private var opacities: [Button: Double] = [:]
    var showsCounts = true

    init() {}

    init?(rawValue: String) {
        for part in rawValue.split(separator: ",") {
            let f = part.split(separator: ":").map(String.init)
            guard f.count >= 2 else { continue }
            if f[0] == "counts" { showsCounts = f[1] != "0"; continue }
            guard let b = Button(rawValue: f[0]) else { continue }
            if f[1] == "0" { hidden.insert(b) }
            if f.count > 2, let percent = Double(f[2]) { setOpacity(percent / 100, for: b) }
        }
    }

    var rawValue: String {
        let buttons = Button.allCases.map { b in
            "\(b.rawValue):\(shows(b) ? 1 : 0):\(Int((opacity(b) * 100).rounded()))"
        }
        return (buttons + ["counts:\(showsCounts ? 1 : 0)"]).joined(separator: ",")
    }

    func shows(_ b: Button) -> Bool { !hidden.contains(b) }
    func opacity(_ b: Button) -> Double { opacities[b] ?? 1 }

    mutating func setShown(_ on: Bool, for b: Button) {
        if on { hidden.remove(b) } else { hidden.insert(b) }
    }
    mutating func setOpacity(_ value: Double, for b: Button) {
        opacities[b] = min(Self.opacityRange.upperBound, max(Self.opacityRange.lowerBound, value))
    }
    mutating func setOpacityForAll(_ value: Double) {
        for b in Button.allCases { setOpacity(value, for: b) }
    }

    /// 设置首页那一行的小字
    var summary: String {
        let off = Button.allCases.filter { !shows($0) }.map(\.title)
        return off.isEmpty ? "全部显示，可逐个屏蔽、调不透明度" : "已屏蔽：" + off.joined(separator: "、")
    }
}

/// 设置 → 右侧按钮
struct DYRailStyleScreen: View {
    @AppStorage(DYRailStyle.key) private var style = DYRailStyle()

    private func shownBinding(_ b: DYRailStyle.Button) -> Binding<Bool> {
        Binding(get: { style.shows(b) }, set: { style.setShown($0, for: b) })
    }
    private func opacityBinding(_ b: DYRailStyle.Button) -> Binding<Double> {
        Binding(get: { style.opacity(b) }, set: { style.setOpacity($0, for: b) })
    }
    /// 各颗不一样时，总滑杆停在平均值上
    private var allOpacity: Binding<Double> {
        Binding(get: {
            let all = DYRailStyle.Button.allCases
            return all.map { style.opacity($0) }.reduce(0, +) / Double(all.count)
        }, set: { style.setOpacityForAll($0) })
    }
    private func percent(_ v: Double) -> String { "\(Int((v * 100).rounded()))%" }

    var body: some View {
        List {
            Section {
                DDSettingRow(icon: "circle.lefthalf.filled", tint: DDSettingTint.gray, title: "全部不透明度",
                             subtitle: percent(allOpacity.wrappedValue)) {
                    Slider(value: allOpacity, in: DYRailStyle.opacityRange, step: 0.05)
                        .frame(width: 150)
                        .accessibilityIdentifier("settings.rail.opacity.all")
                }
                DDSettingRow(icon: "number", tint: DDSettingTint.gray, title: "显示数量",
                             subtitle: "图标下面的点赞、评论、收藏、分享数") {
                    Toggle("显示数量", isOn: $style.showsCounts).labelsHidden().tint(Color(uiColor: .systemGreen))
                        .accessibilityIdentifier("settings.rail.counts")
                }
            }
            ForEach(DYRailStyle.Button.allCases) { b in
                Section {
                    DDSettingRow(icon: b.icon, tint: DDSettingTint.gray, title: b.title) {
                        Toggle(b.title, isOn: shownBinding(b)).labelsHidden().tint(Color(uiColor: .systemGreen))
                            .accessibilityIdentifier("settings.rail.show.\(b.rawValue)")
                    }
                    if style.shows(b) {
                        DDSettingRow(icon: "circle.lefthalf.filled", tint: DDSettingTint.gray, title: "不透明度",
                                     subtitle: percent(style.opacity(b))) {
                            Slider(value: opacityBinding(b), in: DYRailStyle.opacityRange, step: 0.05)
                                .frame(width: 150)
                                .accessibilityIdentifier("settings.rail.opacity.\(b.rawValue)")
                        }
                    }
                }
            }
            Section {
                Button("恢复默认", role: .destructive) { style = DYRailStyle() }
                    .accessibilityIdentifier("settings.rail.reset")
            }
        }
        .navigationTitle("右侧按钮")
        .navigationBarTitleDisplayMode(.inline)
    }
}
