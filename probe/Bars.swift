import SwiftUI
enum DYFloatingBar { static let opacityKey = "bars"; static let opacityRange: ClosedRange<Double> = 0.2...1 }
enum DYMotion { static let keyboard = Animation.easeOut(duration: 0.25) }
struct DYBarGlass<S: Shape>: ViewModifier {
    let shape: S
    @AppStorage(DYFloatingBar.opacityKey) private var stored = 1.0
    private var opacity: Double { min(1, max(DYFloatingBar.opacityRange.lowerBound, stored)) }

    func body(content: Content) -> some View {
        if opacity > 0.99 {
            content.glassEffect(.regular.interactive(), in: shape)
        } else {
            content
                .opacity(opacity)
                .background { shape.fill(.clear).glassEffect(.regular, in: shape).opacity(opacity) }
        }
    }
}


struct BarScene: View {
    @State private var slot = 0
    @State private var pill = DYSlidingPillModel()
    var body: some View {
        ZStack {
            Backdrop()
            VStack(spacing: 30) {
                bar
                HStack(spacing: 0) { ForEach(0..<5) { i in Text("对照").frame(maxWidth: .infinity, maxHeight: .infinity).background { if i == slot { Capsule().fill(.white.opacity(0.2)) } } } }
                    .foregroundStyle(.white).padding(4).frame(height: 52).modifier(DYBarGlass(shape: .capsule))
            }.padding(20)
        }
        .environment(\.colorScheme, .dark)
        .task { try? await Task.sleep(for: .seconds(6)); pill.slide(to: 3); slot = 3 }
    }
    var bar: some View {
        HStack(spacing: 0) { ForEach(["首页", "更多", "隐藏", "消息", "我"], id: \.self) { Text($0).font(.system(size: 16, weight: .semibold)).frame(maxWidth: .infinity, maxHeight: .infinity) } }
            .foregroundStyle(.white)
            .background { DYSlidingPill(model: pill, slot: slot, slots: 5, color: UIColor(white: 1, alpha: 0.2)) }
            .padding(4).frame(height: 52).modifier(DYBarGlass(shape: .capsule))
    }
}
struct KeyScene: View {
    let ignores: Bool
    @State private var text = ""
    @FocusState private var on: Bool
    var body: some View {
        Backdrop().overlay(alignment: .bottom) {
            TextField("发弹幕", text: $text).focused($on).padding(10).background(.white, in: .capsule).padding(.horizontal, 12)
                .modifier(DYKeyboardDock(rest: 80))
        }
        .ignoresSafeArea(ignores ? .all : .container)
        .task { try? await Task.sleep(for: .seconds(1)); on = true }
    }
}
