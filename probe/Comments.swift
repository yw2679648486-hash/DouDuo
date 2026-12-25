import SwiftUI
import UIKit

final class ImageCache: @unchecked Sendable {
    static let shared = ImageCache()
    func loadThumb(_ url: URL, maxPixel: Int) async -> UIImage? {
        let white = url.absoluteString.contains("white")
        return UIGraphicsImageRenderer(size: .init(width: 96, height: 160)).image { c in
            if white { UIColor.white.setFill(); c.fill(.init(x: 0, y: 0, width: 96, height: 160)); return }
            for (i, col) in [UIColor.systemOrange, .systemTeal, .systemPink, .systemIndigo].enumerated() {
                col.setFill(); c.fill(.init(x: i % 2 * 48, y: i / 2 * 80, width: 48, height: 80))
            }
        }
    }
}

struct Mock: View {
    let tone: DYCommentTone; let cover: String
    @Environment(\.colorScheme) private var app
    var body: some View {
        let shape = UnevenRoundedRectangle(topLeadingRadius: 32, bottomLeadingRadius: 0, bottomTrailingRadius: 0, topTrailingRadius: 32)
        VStack(spacing: 0) {
            Text("128 条评论").font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 44)
            Divider()
            VStack(alignment: .leading, spacing: 14) {
                ForEach(["说得好，学到了", tone.title]) { t in
                    HStack(alignment: .top, spacing: 10) {
                        Circle().fill(Color.primary.opacity(0.08)).frame(width: 32, height: 32)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("用户昵称").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                            Text(t).font(.subheadline).foregroundStyle(.primary)
                            Text("3小时前 广东").font(.caption2).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "heart").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }.padding(16)
            Spacer(minLength: 0)
            Divider()
            TextField("说点什么…", text: .constant("")).padding(10).background(Capsule().fill(Color.primary.opacity(0.08))).padding(12)
        }
        .foregroundStyle(.primary)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { if tone != .glass { DYCommentBackdrop(tone: tone, cover: URL(string: cover)).ignoresSafeArea(.container) } }
        .clipped()
        .environment(\.colorScheme, tone.scheme ?? app)
        .glassEffect(tone == .glass ? .regular : .identity, in: shape)
        .clipShape(shape)
    }
}
extension String: @retroactive Identifiable { public var id: String { self } }

struct ToneGrid: View {
    let cover: String
    var body: some View {
        ZStack {
            Backdrop()
            LazyVGrid(columns: [GridItem(), GridItem()], spacing: 10) {
                ForEach(DYCommentTone.allCases) { Mock(tone: $0, cover: cover).frame(height: 270) }
            }.padding(8)
        }
    }
}
struct ToneSheet: View {
    @State private var on = false
    var body: some View {
        Backdrop().fullScreenCover(isPresented: $on) {
            GeometryReader { g in
                Mock(tone: .white, cover: "white").frame(height: g.size.height * 0.62).frame(maxHeight: .infinity, alignment: .bottom)
            }
            .ignoresSafeArea().presentationBackground(.clear)
        }
        .preferredColorScheme(.dark)
        .task { try? await Task.sleep(for: .seconds(1)); on = true }
    }
}
