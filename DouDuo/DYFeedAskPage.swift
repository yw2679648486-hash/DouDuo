import SwiftUI

/// 夹在两条推荐之间的提问页（什么时候出现见 DYFeedAsk）：刚才那条怎么样、这类推得多不多。
/// 两个都选了自动滑到下一条；不想答直接上滑。
struct DYFeedAskPage: View {
    let id: String
    let insets: EdgeInsets
    let onDone: () -> Void
    @Environment(\.verticalSizeClass) private var vSize
    private var ask: DYFeedAsk { .shared }

    var body: some View {
        let subject = ask.subject(id)
        let answer = ask.answers[id] ?? DYFeedAsk.Answer()
        let closed = ask.closed.contains(id) || subject == nil
        VStack(spacing: vSize == .compact ? 14 : 30) {
            if let subject { header(subject) }
            feelRow(answer, closed)
            moreRow(answer, closed, name: typeName(subject))
            Text(closed ? "已经记下了，继续上滑" : "上滑跳过。回答只用来调整这台手机上的推荐，可以在设置里关掉")
                .font(.footnote)
                .foregroundStyle(.white.opacity(0.55))
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: 420)
        .padding(.horizontal, 20)
        .padding(.top, max(insets.top, 20) + 44)
        .padding(.bottom, max(insets.bottom, 20) + 52)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(white: 0.09))
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("douyin.ask.page")
    }

    private func header(_ item: DYAweme) -> some View {
        HStack(spacing: 12) {
            CachedAsyncImage(url: (item.cover ?? item.images.first).flatMap { URL(string: $0) }) { image in
                image.resizable().scaledToFill()
            } placeholder: {
                Color.white.opacity(0.08)
            }
            .frame(width: 54, height: 72)
            .clipShape(RoundedRectangle(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 4) {
                Text("刚才看的").font(.caption).foregroundStyle(.white.opacity(0.55))
                Text(item.desc.isEmpty ? item.author.name : item.desc)
                    .font(.subheadline)
                    .lineLimit(2)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }

    private func feelRow(_ answer: DYFeedAsk.Answer, _ closed: Bool) -> some View {
        VStack(spacing: 14) {
            Text(ask.subject(id)?.isPicture == true ? "这条图文怎么样？" : "这条视频怎么样？").font(.title3.weight(.semibold))
            HStack(spacing: 10) {
                feelButton(.bad, "不喜欢", "hand.thumbsdown", answer)
                feelButton(.soso, "一般", "minus.circle", answer)
                feelButton(.good, "喜欢", "hand.thumbsup", answer)
            }
            .disabled(closed)
        }
    }

    private func feelButton(_ action: DYTaste.Action, _ title: String, _ icon: String, _ answer: DYFeedAsk.Answer) -> some View {
        let on = answer.feel == action
        return Button {
            ask.feel(id, action)
            finish()
        } label: {
            VStack(spacing: 8) {
                Image(systemName: icon).font(.title2).symbolVariant(on ? .fill : .none)
                Text(title).font(.subheadline)
            }
            .frame(maxWidth: .infinity, minHeight: 76)
            .modifier(DYAskChoice(on: on, radius: 18))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier("douyin.ask.feel.\(action.rawValue)")
    }

    private func moreRow(_ answer: DYFeedAsk.Answer, _ closed: Bool, name: String) -> some View {
        VStack(spacing: 14) {
            Text("「\(name)」这类推得怎么样？")
                .font(.title3.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            HStack(spacing: 6) {
                ForEach(DYFeedAsk.choices, id: \.step) { choice in
                    moreButton(choice.step, choice.title, answer)
                }
            }
            .disabled(closed)
        }
    }

    private func moreButton(_ step: Int, _ title: String, _ answer: DYFeedAsk.Answer) -> some View {
        let on = answer.more == step
        return Button {
            ask.more(id, step)
            finish()
        } label: {
            Text(title)
                .font(.footnote.weight(on ? .semibold : .regular))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .padding(.horizontal, 4)
                .frame(maxWidth: .infinity, minHeight: 48)
                .modifier(DYAskChoice(on: on, radius: 14))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier("douyin.ask.more.\(step)")
    }

    private func typeName(_ item: DYAweme?) -> String {
        item.flatMap { DYTaste.typeKey($0) }.map { String($0.dropFirst(2)) } ?? "同类"
    }

    private func finish() {
        if ask.answers[id]?.isFull == true { onDone() }
    }
}

/// 选中的整块反色，和没选的一眼分得开
private struct DYAskChoice: ViewModifier {
    let on: Bool
    let radius: CGFloat
    func body(content: Content) -> some View {
        content
            .foregroundStyle(on ? Color.black : Color.white)
            .background(on ? Color.white : Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: radius))
            .contentShape(Rectangle())
            .animation(DYMotion.quick, value: on)
            .sensoryFeedback(.selection, trigger: on)
    }
}

/// 点「不感兴趣」后弹出来，问具体是哪方面。确定或直接关掉都算不感兴趣，只有「点错了」不算
struct DYDislikePrompt<Host: DYRecommendFeedHost>: ViewModifier {
    let host: Host
    @ObservedObject var feed: DYFeedModel
    @State private var item: DYAweme?
    @State private var shown = false
    @State private var picks: [DYDislikeReason] = []
    @State private var cancelled = false
    /// 弹窗开着时自动连播先别换条
    @State private var hold = DYCommentHold()

    func body(content: Content) -> some View {
        content
            .task(id: host.currentID) { await host.offerAsk() }
            .onChange(of: feed.disliking?.id) { _, id in
                guard id != nil, let target = feed.disliking else { return }
                item = target
                picks = []
                cancelled = false
                hold.busy = true
                shown = true
            }
            .onChange(of: shown) { _, open in
                guard !open, let target = item else { return }
                hold.busy = false
                feed.disliking = nil
                if !cancelled { host.confirmDislike(target.id, picks) }
            }
            .dyBottomSheet(isPresented: $shown, kind: .options) {
                if let item {
                    DYDislikePanel(item: item, picks: $picks,
                                   onCancel: { cancelled = true; shown = false },
                                   onDone: { shown = false })
                }
            }
    }
}

struct DYDislikePanel: View {
    let item: DYAweme
    @Binding var picks: [DYDislikeReason]
    let onCancel: () -> Void
    let onDone: () -> Void
    @State private var listAtTop = true
    @State private var headerHeight: CGFloat = 44

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    section("内容类型", DYDislikeReason.types(item))
                    section("话题", DYDislikeReason.topics(item))
                    section("其他原因", DYDislikeReason.others(item))
                    Text("可以选好几个，只减少选中的；不选就整条都算。直接关掉也算不感兴趣。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, max(16, DYDuoMetrics.windowBottomInset + 4))
                .background {
                    GeometryReader { geometry in
                        Color.clear.preference(key: DYBottomPanelContentHeightKey.self,
                                               value: headerHeight + geometry.size.height)
                    }
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top <= 1 } action: { _, atTop in listAtTop = atTop }
            .modifier(DYPanelDismissGesture(isAtTop: listAtTop, onClose: onDone))
        }
        .foregroundStyle(.primary)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("douyin.dislike.panel")
    }

    private var header: some View {
        ZStack {
            Text("不喜欢哪方面？").font(.subheadline.weight(.semibold))
            HStack {
                Button("点错了", action: onCancel)
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
                    .accessibilityIdentifier("douyin.dislike.cancel")
                Spacer()
                Button("确定", action: onDone)
                    .fontWeight(.semibold)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
                    .accessibilityIdentifier("douyin.dislike.done")
            }
            .font(.subheadline)
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { headerHeight = $0 }
        .contentShape(Rectangle())
        .modifier(DYPanelDismissGesture(onClose: onDone))
    }

    @ViewBuilder
    private func section(_ title: String, _ options: [DYDislikeReason]) -> some View {
        if !options.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text(title).font(.footnote).foregroundStyle(.secondary)
                FlowLayout(spacing: 8) {
                    ForEach(options) { option in chip(option) }
                }
            }
        }
    }

    private func chip(_ option: DYDislikeReason) -> some View {
        let on = picks.contains(option)
        return Button {
            picks = DYDislikeReason.toggle(option, in: picks)
        } label: {
            Text(option.title)
                .font(.subheadline.weight(on ? .semibold : .regular))
                .lineLimit(1)
                .foregroundStyle(Color(uiColor: on ? .systemBackground : .label))
                .padding(.horizontal, 14)
                .frame(minHeight: 40)
                .background(Color(uiColor: .label).opacity(on ? 1 : 0.08), in: .capsule)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .animation(DYMotion.quick, value: on)
        .sensoryFeedback(.selection, trigger: on)
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier("douyin.dislike.\(option.id)")
    }
}
