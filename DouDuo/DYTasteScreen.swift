import SwiftUI

/// 设置 → 我的喜好：本地推荐学到了什么，学歪了可以清空重来。
struct DYTasteScreen: View {
    @State private var asking = false
    private var local: DYLocalFeed { .shared }

    var body: some View {
        let all = local.taste.ranking()
        let liked = Array(all.filter { $0.value > 0.05 }.prefix(12))
        let wants = self.wants
        let pictures = local.taste.ranking("p:").filter { "p:" + $0.name != DYPicture.all }
        let likedPictures = Array(pictures.filter { $0.value > 0.05 }.prefix(8)), otherPictures = Array(pictures.filter { $0.value < -0.05 }.suffix(8).reversed())
        let disliked = Array(all.filter { $0.value < -0.05 }.suffix(12).reversed())
        List {
            Section {
                LabeledContent("学习进度", value: local.learned)
                if !local.status.isEmpty { Text(local.status).font(.subheadline).foregroundStyle(.secondary) }
            } footer: {
                Text("看得比平时多、点赞、收藏、关注、点开评论会加分，刚出来就划走、标「不感兴趣」会减分。图文看停了多久、翻了几张，分动漫图、梗图这些种类分别记。播完自动连播切走的，影响小一些。记录只存在这台手机上，每个账号分开。")
            }
            if !wants.isEmpty {
                Section {
                    ForEach(wants) { want in
                        LabeledContent {
                            Text(Self.level(want.v))
                        } label: {
                            Text(want.key.hasPrefix("#") ? want.key : String(want.key.dropFirst(2)))
                        }
                        .swipeActions { Button("恢复") { local.forgive(want.key) } }
                    }
                } header: { Text("你说过想多看或少看的") } footer: {
                    Text("来自「不感兴趣」里选的和推荐里的提问，时间长了会慢慢变淡。左滑可以恢复。")
                }
            }
            if !liked.isEmpty { Section("比较喜欢") { ForEach(liked) { row($0) } } }
            if !disliked.isEmpty { Section("不太喜欢") { ForEach(disliked) { row($0) } } }
            if !likedPictures.isEmpty { Section("图文里比较喜欢") { ForEach(likedPictures) { row($0) } } }
            if !otherPictures.isEmpty { Section("图文里不太喜欢") { ForEach(otherPictures) { row($0) } } }
            if liked.isEmpty, disliked.isEmpty, pictures.isEmpty {
                Section { Text("再刷一会儿，这里会列出你喜欢和不喜欢的类型。").foregroundStyle(.secondary) }
            }
            Section {
                Button("清空喜好记录", role: .destructive) { asking = true }
                    .accessibilityIdentifier("taste.clear")
            } footer: {
                Text("清空后重新学，抖音账号里的喜欢、收藏和观看历史不受影响。")
            }
        }
        .navigationTitle("我的喜好")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { local.load() }
        .confirmationDialog("清空这个账号在本机的喜好记录？", isPresented: $asking, titleVisibility: .visible) {
            Button("清空", role: .destructive) { local.clear() }
            Button("取消", role: .cancel) {}
        }
    }

    private struct Want: Identifiable { let key: String; let v: Double; var id: String { key } }
    private var wants: [Want] {
        let taste = local.taste
        let all = (taste.wants ?? [:]).keys.map { Want(key: $0, v: taste.wanted($0)) }
        return all.filter { abs($0.v) >= 0.3 }.sorted { a, b in a.v == b.v ? a.key < b.key : a.v > b.v }
    }

    private static func level(_ v: Double) -> String {
        v <= -2.5 ? "基本不推" : v <= -1.5 ? "少很多" : v < 0 ? "少一点" : v < 1.5 ? "多一点" : "多很多"
    }

    private func row(_ e: DYTaste.Entry) -> some View {
        LabeledContent {
            Text("\(e.count) 条").monospacedDigit()
        } label: {
            Text(e.name)
        }
    }
}
