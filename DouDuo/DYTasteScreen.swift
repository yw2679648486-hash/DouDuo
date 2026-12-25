import SwiftUI

/// 设置 → 我的喜好：本地推荐学到了什么，学歪了可以清空重来。
struct DYTasteScreen: View {
    @State private var asking = false
    private var local: DYLocalFeed { .shared }

    var body: some View {
        let all = local.taste.ranking()
        let liked = Array(all.filter { $0.value > 0.05 }.prefix(12))
        let disliked = Array(all.filter { $0.value < -0.05 }.suffix(12).reversed())
        List {
            Section {
                LabeledContent("学习进度", value: local.learned)
                if !local.status.isEmpty { Text(local.status).font(.subheadline).foregroundStyle(.secondary) }
            } footer: {
                Text("看得比平时多、点赞、收藏、关注、点开评论会加分，刚出来就划走、标「不感兴趣」会减分。播完自动连播切走的，影响小一些。记录只存在这台手机上，每个账号分开。")
            }
            if !liked.isEmpty { Section("比较喜欢") { ForEach(liked) { row($0) } } }
            if !disliked.isEmpty { Section("不太喜欢") { ForEach(disliked) { row($0) } } }
            if liked.isEmpty, disliked.isEmpty {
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

    private func row(_ e: DYTaste.Entry) -> some View {
        LabeledContent {
            Text("\(e.count) 条").monospacedDigit()
        } label: {
            Text(e.name)
        }
    }
}
