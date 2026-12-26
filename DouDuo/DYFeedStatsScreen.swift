import SwiftUI

/// 设置 → 推荐效果统计：两种推荐比一比，本地推荐里哪种来源好，猜得准不准；可以导出来用于调整打分。
struct DYFeedStatsScreen: View {
    @State private var rows: [DYFeedRow] = []
    @State private var loaded = false
    @State private var weekOnly = true
    @State private var exported: URL?
    @State private var asking = false

    var body: some View {
        let list = weekOnly ? rows.filter { Double($0.t) / 1000 > Date().timeIntervalSince1970 - 7 * 86400 } : rows
        let web = list.filter { $0.e == "web" }, local = list.filter { $0.e == "local" }
        let phone = list.filter { $0.e == "phone" }, tall = DYFeedSummary.compared(list)
        List {
            Section {
                Picker("时间", selection: $weekOnly) {
                    Text("最近 7 天").tag(true)
                    Text("全部").tag(false)
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("stats.range")
            }
            if list.isEmpty {
                Section { Text(loaded ? "还没有记录，刷一会儿推荐再来看。" : "正在读取…").foregroundStyle(.secondary) }
            } else {
                Section {
                    table([("抖音网页", web), ("本地推荐", local)])
                } header: { Text("两种推荐比一比") } footer: {
                    Text("想比较的话，在「推荐来源」里两种各刷 100 条以上。开着自动连播时「看完」会偏高。")
                }
                if !phone.isEmpty {
                    Section {
                        table([("手机端匿名", phone)])
                    } header: { Text(DYPhoneTrial.title) } footer: {
                        Text("不带登录拿到的公开内容，单独算，不混进上面两种，也不影响喜好。")
                    }
                }
                if !(tall.on.isEmpty && tall.off.isEmpty) {
                    Section {
                        table([("开着时", tall.on), ("关着时", tall.off)])
                        LabeledContent("竖屏短视频占比 开 / 关", value: share(tall.on) + " / " + share(tall.off))
                        let aside = [("70% 竖屏补的", tall.spare), ("启动缓存", tall.cache), ("改设置重排的", tall.remix)].filter { !$0.1.isEmpty }
                        if !aside.isEmpty { table(aside.map { (name: $0.0, rows: $0.1) }) }
                        if tall.other > 0 { LabeledContent("图文、直播等，没算进来", value: "\(tall.other) 条") }
                    } header: { Text("优先竖屏短视频") } footer: {
                        Text("只比本地推荐正常挑出来、你真看过的视频。竖屏短视频 = 竖着的、90 秒以内。175 以前的记录没有当时的情况，不算在内。")
                    }
                }
                Section {
                    LabeledContent("抖音网页", value: hit(web))
                    LabeledContent("本地推荐", value: hit(local))
                } header: { Text("喜好猜得准不准") } footer: {
                    Text("一条你喜欢的和一条不喜欢的放一起，喜欢的那条打分更高的机会。50% 等于瞎猜，越高越准。")
                }
                Section {
                    LabeledContent("抖音网页", value: variety(web))
                    LabeledContent("本地推荐", value: variety(local))
                } header: { Text("种类多不多") } footer: {
                    Text("每 20 条里平均有几种类型；10 条里同一大类最多连着推几条。")
                }
                if !local.isEmpty {
                    Section("本地推荐从哪来") {
                        table([("网页推荐", local.filter { $0.k == nil && $0.o == "web" }),
                               ("相关视频", local.filter { $0.k == nil && $0.o == "related" }),
                               ("关注的人", local.filter { $0.k == nil && $0.o == "follow" }),
                               ("喜欢的作者", local.filter { $0.k == nil && $0.o == "creator" }),
                               ("搜来的图文", local.filter { $0.k == nil && $0.o == "search" }),
                               ("没看过的类型", local.filter { $0.k == "explore" }),
                               ("相近的类型", local.filter { $0.k == "near" }),
                               ("好久没推的", local.filter { $0.k == "back" }),
                               ("划走过再试", local.filter { $0.k == "retry" })])
                    }
                }
                let pictures = Array(DYFeedSummary.pictures(list).prefix(8))
                if !pictures.isEmpty {
                    Section {
                        table(pictures)
                    } header: { Text("图文按种类") } footer: { Text("「看完」是每张都正常看过。") }
                }
                answers(list)
                Section("按视频长短") {
                    table([("30 秒内", list.filter { $0.i == nil && $0.d <= 30 }),
                           ("30～90 秒", list.filter { $0.d > 30 && $0.d <= 90 }),
                           ("1 分半～3 分", list.filter { $0.d > 90 && $0.d <= 180 }),
                           ("3 分钟以上", list.filter { $0.d > 180 })])
                }
            }
            if !rows.isEmpty {
                Section {
                    if let exported {
                        ShareLink(item: exported) { Label("导出统计", systemImage: "square.and.arrow.up") }
                            .accessibilityIdentifier("stats.export")
                    }
                    Button("清空统计", role: .destructive) { asking = true }
                        .accessibilityIdentifier("stats.clear")
                } footer: {
                    Text("统计只存在这台手机上，留最近 \(DYFeedStatsStore.keep) 条，不会自动发给任何人。导出的文件里有视频的分类、话题、长短，你看了多久、点没点赞，当时为什么挑中它、竖的横的、开着哪些推荐设置，不感兴趣的原因和提问的回答，还有你对各种类型的喜好；没有标题、作者名和账号。")
                }
            }
        }
        .navigationTitle("推荐效果统计")
        .navigationBarTitleDisplayMode(.inline)
        .task { await reload() }
        .confirmationDialog("清空这个账号在本机的推荐统计？", isPresented: $asking, titleVisibility: .visible) {
            Button("清空", role: .destructive) {
                DYLocalFeed.shared.clearStats()
                rows = []
                exported = nil
            }
            Button("取消", role: .cancel) {}
        } message: { Text("「我的喜好」不受影响。") }
    }

    private func reload() async {
        rows = await DYLocalFeed.shared.statRows()
        loaded = true
        exported = await DYLocalFeed.shared.exportStats()
    }

    /// 提问的回答、不感兴趣的原因；一次都没有就不占地方
    @ViewBuilder
    private func answers(_ list: [DYFeedRow]) -> some View {
        let asked = DYFeedSummary.asked(list), reasons = Array(DYFeedSummary.reasons(list).prefix(10))
        if asked.asked > 0 {
            Section("提问的回答") {
                LabeledContent("问了几次", value: "\(asked.asked) 次，答了 \(asked.answered) 次")
                LabeledContent("喜欢 / 一般 / 不喜欢", value: "\(asked.good) / \(asked.soso) / \(asked.bad)")
                LabeledContent("推多了 / 刚好 / 想多看", value: "\(asked.less) / \(asked.right) / \(asked.more)")
            }
        }
        if !reasons.isEmpty {
            Section("不感兴趣的原因") {
                ForEach(reasons, id: \.name) { reason in LabeledContent(reason.name, value: "\(reason.count) 次") }
            }
        }
    }

    private func share(_ rows: [DYFeedRow]) -> String {
        DYFeedSummary.tallShort(rows).map { "\(Int(($0 * 100).rounded()))%" } ?? "-"
    }

    private func hit(_ rows: [DYFeedRow]) -> String {
        DYFeedSummary.hitRate(rows).map { "\(Int(($0 * 100).rounded()))%" } ?? "记录还太少"
    }

    private func variety(_ rows: [DYFeedRow]) -> String {
        DYFeedSummary.variety(rows).map { "\(String(format: "%.1f", $0.kinds)) 种，同类最多 \($0.most) 条" } ?? "记录还太少"
    }

    private func table(_ groups: [(name: String, rows: [DYFeedRow])]) -> some View {
        Grid(alignment: .trailing, horizontalSpacing: 6, verticalSpacing: 10) {
            GridRow {
                Text("").gridColumnAlignment(.leading)
                ForEach(["条数", "看完", "秒划走", "平均看", "赞藏"], id: \.self) { Text($0).frame(maxWidth: .infinity, alignment: .trailing) }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            ForEach(groups, id: \.name) { g in
                let s = DYFeedSummary(g.rows)
                GridRow {
                    Text(g.name).fixedSize()
                    Text("\(s.count)")
                    Text(percent(s.finished, s))
                    Text(percent(s.skipped, s))
                    Text(s.count == 0 ? "-" : "\(Int(s.seconds.rounded()))秒")
                    Text(percent(s.loved, s))
                }
                .font(.footnote.monospacedDigit())
                .accessibilityElement(children: .combine)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
    }

    private func percent(_ v: Double, _ s: DYFeedSummary) -> String { s.count == 0 ? "-" : "\(Int((v * 100).rounded()))%" }
}
