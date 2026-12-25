import SwiftUI

/// 播放页右侧按钮的显示设置：每颗可以单独屏蔽，不透明度整列一起调，数量文字可以整体关掉。
/// 存成一行文字：`like:1,share:0,counts:0,opacity:80`，没写到的用默认值（显示、100%）。
/// 以前每颗各存一个不透明度（`like:1:80`），读到这种就取平均。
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
    private(set) var opacity: Double = 1
    var showsCounts = true

    init() {}

    init?(rawValue: String) {
        var unified: Double?, old: [Double] = []
        for part in rawValue.split(separator: ",") {
            let f = part.split(separator: ":").map(String.init)
            guard f.count >= 2 else { continue }
            if f[0] == "counts" { showsCounts = f[1] != "0"; continue }
            if f[0] == "opacity" { unified = Double(f[1]); continue }
            guard let b = Button(rawValue: f[0]) else { continue }
            if f[1] == "0" { hidden.insert(b) }
            if f.count > 2, let percent = Double(f[2]) { old.append(percent) }
        }
        if let percent = unified ?? (old.isEmpty ? nil : old.reduce(0, +) / Double(old.count)) { setOpacity(percent / 100) }
    }

    var rawValue: String {
        let buttons = Button.allCases.map { "\($0.rawValue):\(shows($0) ? 1 : 0)" }
        return (buttons + ["counts:\(showsCounts ? 1 : 0)", "opacity:\(Int((opacity * 100).rounded()))"]).joined(separator: ",")
    }

    func shows(_ b: Button) -> Bool { !hidden.contains(b) }

    mutating func setShown(_ on: Bool, for b: Button) {
        if on { hidden.remove(b) } else { hidden.insert(b) }
    }
    mutating func setOpacity(_ value: Double) {
        guard value.isFinite else { return }
        opacity = min(Self.opacityRange.upperBound, max(Self.opacityRange.lowerBound, value))
    }

    /// 设置首页那一行的小字
    var summary: String {
        let off = Button.allCases.filter { !shows($0) }.map(\.title)
        return off.isEmpty ? "全部显示，不透明度 \(Int((opacity * 100).rounded()))%" : "已屏蔽：" + off.joined(separator: "、")
    }
}

/// 设置 → 右侧按钮
struct DYRailStyleScreen: View {
    @AppStorage(DYRailStyle.key) private var style = DYRailStyle()

    private func shownBinding(_ b: DYRailStyle.Button) -> Binding<Bool> {
        Binding(get: { style.shows(b) }, set: { style.setShown($0, for: b) })
    }
    private var opacity: Binding<Double> { Binding(get: { style.opacity }, set: { style.setOpacity($0) }) }

    var body: some View {
        List {
            Section {
                DDSettingRow(icon: "circle.lefthalf.filled", tint: DDSettingTint.gray, title: "不透明度",
                             subtitle: "\(Int((style.opacity * 100).rounded()))%") {
                    Slider(value: opacity, in: DYRailStyle.opacityRange, step: 0.05)
                        .frame(width: 150)
                        .accessibilityIdentifier("settings.rail.opacity")
                }
                DDSettingRow(icon: "number", tint: DDSettingTint.gray, title: "显示数量",
                             subtitle: "图标下面的点赞、评论、收藏、分享数") {
                    Toggle("显示数量", isOn: $style.showsCounts).labelsHidden().tint(Color(uiColor: .systemGreen))
                        .accessibilityIdentifier("settings.rail.counts")
                }
            }
            Section {
                ForEach(DYRailStyle.Button.allCases) { b in
                    DDSettingRow(icon: b.icon, tint: DDSettingTint.gray, title: b.title) {
                        Toggle(b.title, isOn: shownBinding(b)).labelsHidden().tint(Color(uiColor: .systemGreen))
                            .accessibilityIdentifier("settings.rail.show.\(b.rawValue)")
                    }
                }
            } header: { Text("显示哪些按钮") }
            Section {
                Button("恢复默认", role: .destructive) { style = DYRailStyle() }
                    .accessibilityIdentifier("settings.rail.reset")
            }
        }
        .navigationTitle("右侧按钮")
        .navigationBarTitleDisplayMode(.inline)
    }
}
