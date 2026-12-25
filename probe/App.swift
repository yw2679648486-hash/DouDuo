import SwiftUI

@main struct ProbeApp: App {
    var body: some Scene { WindowGroup {
        switch ProcessInfo.processInfo.environment["SCENE"] ?? "" {
        case "bar": BarScene()
        case "key1": KeyScene(ignores: true)
        case "key2": KeyScene(ignores: false)
        case "toneC": ToneGrid(cover: "color").preferredColorScheme(.dark)
        case "toneW": ToneGrid(cover: "white").preferredColorScheme(.light)
        case "sheet": ToneSheet()
        default: Shot()
        }
    } }
}

struct Backdrop: View {
    var body: some View {
        Canvas { c, s in
            let colors: [Color] = [.white, .black, .orange, .teal, .pink, .yellow, .indigo, .green]
            var y: CGFloat = 0; var i = 0
            while y < s.height {
                var x: CGFloat = 0; var j = 0
                while x < s.width { c.fill(Path(CGRect(x: x, y: y, width: 23, height: 17)), with: .color(colors[(i * 3 + j) % colors.count])); x += 23; j += 1 }
                y += 17; i += 1
            }
        }.ignoresSafeArea(.container)
    }
}

struct Shot: View {
    var body: some View {
        ZStack {
            Backdrop()
            VStack(spacing: 14) {
                Text("A whole  B split  C clear+tint  D material").font(.caption).background(.black).foregroundStyle(.white)
                ForEach([1, 0.95, 0.8, 0.6, 0.4, 0.2], id: \.self) { k in
                    HStack(spacing: 6) {
                        label.glassEffect(.regular.interactive(), in: .capsule).opacity(k)
                        label.opacity(k).background { Capsule().fill(.clear).glassEffect(.regular, in: .capsule).opacity(k) }
                        label.opacity(k).glassEffect(.clear.tint(.black.opacity(0.5 * k)), in: .capsule)
                        label.opacity(k).background(.ultraThinMaterial.opacity(k), in: .capsule)
                    }
                    Text("\(Int(k * 100))%").font(.caption2).background(.black).foregroundStyle(.white)
                }
            }
        }
        .environment(\.colorScheme, .dark)
    }
    var label: some View {
        HStack(spacing: 0) {
            Text("首页").frame(maxWidth: .infinity, maxHeight: .infinity).background(Capsule().fill(.white.opacity(0.2)))
            Text("我").frame(maxWidth: .infinity)
        }
        .font(.system(size: 15, weight: .semibold)).foregroundStyle(.white).padding(4).frame(height: 52).frame(maxWidth: .infinity)
    }
}
