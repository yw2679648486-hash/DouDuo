import SwiftUI

/// 设置 → 登录诊断记录：看登录现在怎样、最近问了几次、抖音怎么回的；可以导出来查频繁掉登录
struct DYCheckLogScreen: View {
    @State private var rows: [DYCheckRow] = []
    @State private var exported: URL?
    @State private var asking = false

    var body: some View {
        List {
            Section {
                LabeledContent("登录状态", value: DYLoginCheck.shared.state.title)
                    .accessibilityIdentifier("checklog.state")
            } footer: {
                Text("只有账号资料接口隔 30 秒以上两次都说没登录，才算失效。单个列表、评论没放行不算，断网、超时也不算。")
            }
            if rows.isEmpty {
                Section { Text("还没有记录。").foregroundStyle(.secondary) }
            } else {
                Section("最近的记录") {
                    ForEach(rows.reversed().prefix(60)) { row in
                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text(row.k.title)
                                Spacer()
                                Text(Date(timeIntervalSince1970: Double(row.t)), format: .dateTime.month().day().hour().minute().second())
                                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                            }
                            Text(row.r.title + detail(row)).font(.footnote).foregroundStyle(.secondary)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
                Section {
                    if let exported {
                        ShareLink(item: exported) { Label("导出记录", systemImage: "square.and.arrow.up") }
                            .accessibilityIdentifier("checklog.export")
                    }
                    Button("清空记录", role: .destructive) { asking = true }
                        .accessibilityIdentifier("checklog.clear")
                } footer: {
                    Text("只存在这台手机上，留最近 \(DYCheckLog.keep) 条，不会自动发给任何人。里面只有时间、版本、接口代号、状态码、本机有没有登录信息、怎么判断的；没有账号、昵称、登录信息和接口原文。")
                }
            }
        }
        .navigationTitle("登录诊断记录")
        .navigationBarTitleDisplayMode(.inline)
        .task { reload() }
        .confirmationDialog("清空本机的登录诊断记录？", isPresented: $asking, titleVisibility: .visible) {
            Button("清空", role: .destructive) {
                DYCheckLog.shared.clear()
                rows = []
                exported = nil
            }
            Button("取消", role: .cancel) {}
        } message: { Text("登录和「我的喜好」不受影响。") }
    }

    private func reload() {
        rows = DYCheckLog.shared.rows
        exported = DYCheckLog.shared.export(settings: [
            "推荐来源": DYFeedSource.current.title,
            DYPhoneTrial.title: DYPhoneTrial.shared.active ? "开" : "关",
            "优先竖屏短视频": DYTallShort.isOn ? "开" : "关"])
    }

    private func detail(_ row: DYCheckRow) -> String {
        var parts: [String] = []
        if let h = row.h { parts.append("HTTP \(h)") }
        if let c = row.c { parts.append("业务码 \(c)") }
        if let n = row.n { parts.append("\(n) 条") }
        return parts.isEmpty ? "" : "（" + parts.joined(separator: "，") + "）"
    }
}
