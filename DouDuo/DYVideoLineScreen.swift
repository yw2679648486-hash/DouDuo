import SwiftUI

/// 设置 → 清晰度 → 视频线路：选线路，用正在看的这条视频实测各线路
struct DYVideoLineScreen: View {
    @AppStorage(DYVideoLine.key) private var line = DYVideoLine.auto
    @State private var results: [DYVideoLine: DYLineSpeed] = [:]
    @State private var testing: DYVideoLine?
    @State private var note: String?
    @State private var usedHost: String?
    @State private var task: Task<Void, Never>?

    private static let measured: [DYVideoLine] = [.overseas, .partner, .domestic]

    var body: some View {
        List {
            Section {
                ForEach(DYVideoLine.allCases) { item in
                    Button { pick(item) } label: { row(item) }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(line == item ? .isSelected : [])
                        .accessibilityIdentifier("settings.line.\(item.rawValue)")
                }
            } footer: {
                Text("换线路只换下载节点，画质和文件都一样。选了固定线路，遇到这条线路没有的视频，或者实在太慢时，仍会自动换。直播不受影响。")
            }
            Section {
                Button {
                    if testing == nil { start() } else { stop() }
                } label: {
                    HStack {
                        Text(testing == nil ? "测速" : "停止测速")
                        Spacer()
                        if testing != nil { ProgressView() }
                    }
                }
                .accessibilityIdentifier("settings.line.test")
                if let note { Text(note).font(.footnote).foregroundStyle(.secondary) }
            } footer: {
                Text("用最近播放的视频测，每条线路最多 3 秒，一共用掉几 MB 到几十 MB 流量。")
            }
            if let usedHost {
                Section {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(DYVideoLine.describe(host: usedHost))
                        Text(usedHost).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                    .accessibilityElement(children: .combine)
                } header: { Text("最近播放的视频用的是") }
            }
        }
        .navigationTitle("视频线路")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { usedHost = DYStreamStore.shared.lineProbe()?.host }
        .onDisappear { stop() }
    }

    private func row(_ item: DYVideoLine) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                Text(item.detail).font(.caption).foregroundStyle(.secondary)
                if let r = results[item] {
                    Text(r.text).font(.caption.monospacedDigit()).foregroundStyle(r.ok ? Color.green : Color.orange)
                }
            }
            Spacer(minLength: 8)
            if testing == item { ProgressView() }
            else if line == item { Image(systemName: "checkmark").foregroundStyle(.tint).fontWeight(.semibold) }
        }
        .contentShape(Rectangle())
    }

    private func pick(_ item: DYVideoLine) {
        guard line != item else { return }
        line = item
        DYStreamStore.shared.lineChanged()
        DYLiveModel.log("DDLINE pick=\(item.rawValue)")
    }

    private func start() {
        guard let source = DYStreamStore.shared.lineProbe()?.source else {
            note = "先回去播放一条视频，再来测速。"
            return
        }
        results = [:]; note = nil
        task = Task {
            for item in Self.measured {
                guard !Task.isCancelled else { return }
                testing = item
                let r = await DYLineSpeed.measure(item, source: source)
                guard !Task.isCancelled else { return }
                results[item] = r
                DYLiveModel.log("DDLINE test=\(item.rawValue) \(r.text)")
            }
            testing = nil
            if let best = results.filter({ $0.value.ok }).max(by: { $0.value.bytesPerSecond < $1.value.bytesPerSecond }) {
                note = "这次最快的是\(best.key.title)。不同视频会有差别，拿不准就用自动。"
            } else {
                note = "三条线路都没测成，请检查网络后再试。"
            }
        }
    }

    private func stop() { task?.cancel(); task = nil; testing = nil }
}

/// 一条线路的实测结果
struct DYLineSpeed: Sendable {
    var firstByte: Double = 0
    var bytesPerSecond: Double = 0
    var failure: String?
    var ok: Bool { failure == nil }
    var text: String {
        failure ?? String(format: "首包 %.2f 秒，%.1f MB/s", firstByte, bytesPerSecond / 1_048_576)
    }

    static func measure(_ line: DYVideoLine, source: URL) async -> DYLineSpeed {
        guard let node = await line.resolve(source, headers: DYMedia.headers) else {
            return .init(failure: "这条视频没有这条线路")
        }
        // 每条线路用新会话：不沿用播放时已经建好的连接，比较才公平
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.timeoutIntervalForRequest = 6
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        var r = URLRequest(url: node)
        DYMedia.headers.forEach { r.setValue($1, forHTTPHeaderField: $0) }
        r.setValue("bytes=0-16777215", forHTTPHeaderField: "Range")
        let t0 = Date()
        let chunks = DYChunkStream(session: session, request: r, priority: 0.5)
        defer { chunks.cancel() }
        do {
            let response = try await chunks.response()
            guard let code = (response as? HTTPURLResponse)?.statusCode, code == 206 || code == 200 else {
                return .init(failure: "节点拒绝了请求（\((response as? HTTPURLResponse)?.statusCode ?? 0)）")
            }
            let first = Date().timeIntervalSince(t0)
            var got = 0
            for try await piece in chunks.data {
                got += piece.count
                if Date().timeIntervalSince(t0) - first >= 3 { break }
            }
            let span = max(0.05, Date().timeIntervalSince(t0) - first)
            guard got > 0 else { return .init(failure: "没有收到数据") }
            return .init(firstByte: first, bytesPerSecond: Double(got) / span)
        } catch {
            return .init(failure: "连接失败")
        }
    }
}
