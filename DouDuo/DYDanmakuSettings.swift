import SwiftUI

/// 弹幕设置：设置 → 弹幕设置，或者在播放页长按「弹」按钮打开，同一个页面。
struct DYDanmakuSettingsScreen: View {
    @AppStorage("douyin_danmaku_v1") private var enabled = true
    @AppStorage(DYDanmakuStyle.opacityKey) private var opacity = DYDanmakuStyle.defaultOpacity
    @AppStorage(DYDanmakuStyle.fontSizeKey) private var fontSize = DYDanmakuStyle.defaultFontSize
    @AppStorage(DYDanmakuPolicy.densityKey) private var density = DYDanmakuPolicy.Density.standard.rawValue
    @AppStorage(DYDanmakuEntry.key) private var entryOn = DYDanmakuEntry.defaultOn
    @AppStorage(DYDanmakuBlock.storageKey) private var block = DYDanmakuBlock()
    @State private var input = ""
    @State private var feedback = ""

    var body: some View {
        List {
            Section {
                DDSettingRow(icon: "text.bubble.fill", tint: DDSettingTint.orange, title: "显示弹幕") {
                    Toggle("显示弹幕", isOn: $enabled).labelsHidden().tint(Color(uiColor: .systemGreen))
                        .accessibilityIdentifier("danmaku.settings.enabled")
                }
                DDSettingRow(icon: "circle.lefthalf.filled", tint: DDSettingTint.orange, title: "不透明度",
                             subtitle: "\(Int((opacity * 100).rounded()))%") {
                    Slider(value: $opacity, in: DYDanmakuStyle.opacityRange, step: 0.05)
                        .frame(width: 170)
                        .accessibilityIdentifier("douyin.danmaku.opacity")
                }
                DDSettingRow(icon: "textformat.size", tint: DDSettingTint.orange, title: "字体大小",
                             subtitle: "\(Int(fontSize.rounded())) pt") {
                    Slider(value: $fontSize, in: DYDanmakuStyle.fontSizeRange, step: 1)
                        .frame(width: 170)
                        .accessibilityIdentifier("douyin.danmaku.fontSize")
                }
                DDSettingRow(icon: "line.3.horizontal.decrease", tint: DDSettingTint.orange, title: "弹幕密度") {
                    Picker("弹幕密度", selection: $density) {
                        ForEach(DYDanmakuPolicy.Density.allCases) { Text($0.title).tag($0.rawValue) }
                    }
                    .labelsHidden()
                    .accessibilityIdentifier("douyin.danmaku.density")
                }
            } header: { Text("显示") }

            Section {
                HStack(spacing: 12) {
                    TextField("输入要屏蔽的词", text: $input)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.done)
                        .onSubmit(add)
                        .accessibilityIdentifier("danmaku.block.input")
                    Button("添加", action: add)
                        .font(.subheadline.weight(.semibold))
                        .buttonStyle(.borderless)
                        .disabled(input.trimmingCharacters(in: .whitespaces).isEmpty)
                        .accessibilityIdentifier("danmaku.block.add")
                }
                ForEach(block.words, id: \.self) { word in
                    HStack {
                        Text(word).lineLimit(1)
                        Spacer(minLength: 8)
                        Button("删除 " + word, systemImage: "minus.circle.fill") { block.remove(word) }
                            .labelStyle(.iconOnly)
                            .buttonStyle(.borderless)
                            .foregroundStyle(Color(uiColor: .systemRed))
                    }
                }
                .onDelete { at in at.map { block.words[$0] }.forEach { block.remove($0) } }
            } header: { Text("弹幕屏蔽") } footer: {
                Text(feedback.isEmpty ? "弹幕里含有这个词就不显示，忽略大小写和空格。屏幕上已经有的也会马上消失。" : feedback)
            }

            Section {
                DDSettingRow(icon: "character.bubble", tint: DDSettingTint.orange, title: "「弹」按钮",
                             subtitle: "在博主名上方。点一下发弹幕，长按打开这个页面") {
                    Toggle("「弹」按钮", isOn: $entryOn).labelsHidden().tint(Color(uiColor: .systemGreen))
                        .accessibilityIdentifier("settings.danmakuEntry")
                }
            }
        }
        .navigationTitle("弹幕设置")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func add() {
        switch block.add(input) {
        case .added: feedback = ""; input = ""
        case .duplicate: feedback = "这个词已经屏蔽了"
        case .invalid: feedback = "请输入 \(DYDanmakuBlock.maximumLength) 个字以内的词"
        }
    }
}

/// 长按「弹」弹出来的那一份：先露半屏，上面还能看到弹幕跟着变
struct DYDanmakuSettingsSheet: View {
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            DYDanmakuSettingsScreen()
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("完成") { dismiss() }.accessibilityIdentifier("danmaku.settings.done")
                    }
                }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}
