import SwiftUI

/// 完整设置页：「更多 → 设置」点进来。行样式与 GuoDuo 一致：苹果设置同款分组定色图标块、绿色开关 + 标题 / 小字说明 + 右侧控件。
/// 当前视频相关的操作（转发 / 不感兴趣 / 下载 / 倍速 / 静音 / 听书 / 自动连播 / 发弹幕）和铺满宽度都在播放页菜单，这里不重复。
struct DYSettingsScreen: View {
    /// 清缓存后让宿主把当前视频重新挂回播放器
    var onCacheCleared: () -> Void = {}
    var offlineCandidateSource: ((Int) async throws -> [DYAweme])?
    var offlineInteractionBridge: DouyinBridge?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme
    @Environment(\.colorScheme) private var scheme
    @AppStorage(DDAppearance.key) private var appearance = DDAppearance.dark.rawValue
    @AppStorage(DYRailStyle.key) private var railStyle = DYRailStyle()
    @AppStorage(DYFloatingBar.opacityKey) private var barOpacity = 1.0
    @AppStorage(DYPauseMemory.key) private var remembersPause = false
    @AppStorage(DYDuoStatusPrefs.outerShowKey) private var outerStatusShown = false
    @AppStorage(DYDuoStatusPrefs.barImmersiveHideKey) private var barImmersiveHide = false
    @AppStorage(DDFrameRateCap.key) private var cap60 = false
    @AppStorage(DYLetterboxFill.key) private var letterboxStyle = DYLetterboxFill.defaultStyle
    @AppStorage(DYCommentTone.key) private var commentTone = DYCommentTone.defaultTone
    @AppStorage(DYCommentPlayback.key) private var commentPlayback = DYCommentPlayback.defaultMode
    @AppStorage(DYFeedSource.key) private var feedSource = DYFeedSource.defaultSource
    @AppStorage(DYShortMixLevel.key) private var shortMix = DYShortMixLevel.defaultLevel
    @AppStorage(DYPictureMix.key) private var pictureMix = DYPictureMix.defaultMix
    @AppStorage(DYFeedAsk.Rate.key) private var askRate = DYFeedAsk.Rate.defaultRate
    @AppStorage(DYTallShort.key) private var tallShort = false
    @AppStorage(DYPhoneTrial.key) private var phoneTrial = false
    @AppStorage(DYVideoLine.key) private var videoLine = DYVideoLine.auto
    @AppStorage(DYAutoPiP.storageKey) private var autoPiP = false
    @AppStorage(DYLaunchMute.key) private var launchMuted = false
    @AppStorage(DYLaunchAutoNext.key) private var launchAutoNext = false
    @AppStorage(DYHashtagFilter.storageKey) private var blockedHashtags = ""
    @AppStorage(DYFeedExtras.liveKey) private var feedLive = true
    @AppStorage(DYFeedExtras.adKey) private var feedAds = true
    @AppStorage(DYFeedExtras.productKey) private var feedProduct = true
    @AppStorage("douyin_danmaku_v1") private var danmakuEnabled = true
    @State private var twoFingerExpanded = false
    @AppStorage(DYDMNotificationSettings.notifyKey) private var dmNotifications = true
    @AppStorage("douyin_wide_landscape_v1") private var landscapeOnly = false
    @AppStorage("douyin_portrait_mix_v1") private var portraitMix = false
    @AppStorage(DYVideoCodec.key) private var codec = DYVideoCodec.auto
    @State private var decodeInfo = ""
    @AppStorage(DYVideoQuality.wifiKey) private var wifiQuality = DYVideoQuality.auto.rawValue
    @AppStorage(DYVideoQuality.cellularKey) private var cellularQuality = DYVideoQuality.auto.rawValue
    @State private var cacheBytes: Int64?
    @State private var feedback = FCFeedbackStore.shared
    @ObservedObject private var notices = ODNoticeStore.shared

    private var accent: Color { theme.accent.color(for: scheme) }
    var body: some View {
        NavigationStack {
            List {
                Section {
                    DDSettingRow(icon: "circle.lefthalf.filled", tint: DDSettingTint.gray, title: "外观") {
                        Picker("外观", selection: $appearance) {
                            ForEach(DDAppearance.allCases) { mode in
                                Text(mode.title).tag(mode.rawValue)
                            }
                        }
                        .pickerStyle(.segmented)
                        .frame(width: 192)
                        .accessibilityIdentifier("settings.appearance")
                    }
                    NavigationLink {
                        DYRailStyleScreen()
                    } label: {
                        DDSettingRow(icon: "slider.horizontal.3", tint: DDSettingTint.gray, title: "右侧按钮",
                                     subtitle: railStyle.summary) { EmptyView() }
                    }
                    .accessibilityIdentifier("settings.rail")
                    DDSettingRow(icon: "capsule", tint: DDSettingTint.gray, title: "上下栏不透明度",
                                 subtitle: "\(Int((barOpacity * 100).rounded()))%") {
                        Slider(value: $barOpacity, in: DYFloatingBar.opacityRange, step: 0.05)
                            .frame(width: 150)
                            .accessibilityIdentifier("settings.bars.opacity")
                    }
                } header: { Text("界面") }

                Section {
                    if DYDuoMetrics.isDuoHardware {
                        DDSettingRow(icon: "clock", tint: DDSettingTint.gray, title: "外屏显示时间 / 电池",
                                     subtitle: outerStatusShown ? "合上用外屏时，播放中也一直显示" : "合上用外屏播放时藏起来，画面更干净") {
                            Toggle("外屏显示时间 / 电池", isOn: $outerStatusShown).labelsHidden().tint(Color(uiColor: .systemGreen))
                                .accessibilityIdentifier("settings.duoOuterStatus")
                        }
                    } else {
                        DDSettingRow(icon: "clock", tint: DDSettingTint.gray, title: "沉浸时隐藏时间 / 电池",
                                     subtitle: barImmersiveHide ? "沉浸模式播放时藏起来，暂停后恢复" : "沉浸模式播放时照常显示") {
                            Toggle("沉浸时隐藏时间 / 电池", isOn: $barImmersiveHide).labelsHidden().tint(Color(uiColor: .systemGreen))
                                .accessibilityIdentifier("settings.barImmersiveHideStatus")
                        }
                    }
                } header: { Text("状态栏") }

                Section {
                    DDSettingRow(icon: "wifi", tint: DDSettingTint.blue, title: "Wi-Fi 清晰度") {
                        Picker("Wi-Fi 清晰度", selection: $wifiQuality) {
                            ForEach(DYVideoQuality.allCases) { Text($0.title).tag($0.rawValue) }
                        }
                        .labelsHidden()
                        .accessibilityIdentifier("settings.quality.wifi")
                    }
                    DDSettingRow(icon: "antenna.radiowaves.left.and.right", tint: DDSettingTint.blue, title: "蜂窝数据清晰度") {
                        Picker("蜂窝数据清晰度", selection: $cellularQuality) {
                            ForEach(DYVideoQuality.allCases) { Text($0.title).tag($0.rawValue) }
                        }
                        .labelsHidden()
                        .accessibilityIdentifier("settings.quality.cellular")
                    }
                    DDSettingRow(icon: "cpu", tint: DDSettingTint.blue, title: "解码格式", subtitle: codec.detail) {
                        Picker("解码格式", selection: $codec) {
                            ForEach(DYVideoCodec.allCases) { Text($0.title).tag($0) }
                        }
                        .labelsHidden()
                        .accessibilityIdentifier("settings.codec")
                    }
                    NavigationLink {
                        DYVideoLineScreen()
                    } label: {
                        DDSettingRow(icon: "network", tint: DDSettingTint.blue, title: "视频线路",
                                     subtitle: videoLine.title) { EmptyView() }
                    }
                    .accessibilityIdentifier("settings.line")
                } header: { Text("清晰度") } footer: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("自动：用这条视频最清晰的一档。选固定清晰度时，没有这一档就用比它低的最近一档。清晰度和解码格式从后面的视频起生效，没有选的格式就用另一种。")
                        if !decodeInfo.isEmpty { Text("正在看的视频：" + decodeInfo) }
                    }
                    .task { decodeInfo = await DYDecodeInfo.describe() ?? "" }
                }

                DYEnhanceSettingSection()

                Section {
                    DDSettingRow(icon: "sun.max.fill", tint: DDSettingTint.orange, title: "视频背景",
                                 subtitle: "视频没铺满时，上下左右用什么铺底") {
                        Picker("视频背景", selection: $letterboxStyle) {
                            ForEach(DYLetterboxStyle.allCases) { Text($0.title).tag($0) }
                        }
                        .labelsHidden()
                        .accessibilityIdentifier("settings.letterbox")
                    }
                    DDSettingRow(icon: "bubble.left.fill", tint: DDSettingTint.orange, title: "评论区背景",
                                 subtitle: "文字深浅会跟着底色自动变") {
                        Picker("评论区背景", selection: $commentTone) {
                            ForEach(DYCommentTone.allCases) { Text($0.title).tag($0) }
                        }
                        .labelsHidden()
                        .accessibilityIdentifier("settings.commentTone")
                    }
                    DDSettingRow(icon: "leaf.fill", tint: DDSettingTint.orange, title: "省电帧率",
                                 subtitle: "划视频的收尾动画最多 60 帧，省电少发热；手指拖动时不受影响") {
                        Toggle("省电帧率", isOn: $cap60).labelsHidden().tint(Color(uiColor: .systemGreen))
                            .accessibilityIdentifier("settings.cap60")
                    }
                    DDSettingRow(icon: "speaker.slash.fill", tint: DDSettingTint.orange, title: "打开时默认静音", subtitle: "不打断正在放的音乐") {
                        Toggle("打开时默认静音", isOn: $launchMuted).labelsHidden().tint(Color(uiColor: .systemGreen))
                            .accessibilityIdentifier("settings.launch.muted")
                    }
                    DDSettingRow(icon: "forward.end.fill", tint: DDSettingTint.orange, title: "打开时自动连播",
                                 subtitle: "每次打开 App 都先开启连播，播完自动下一条") {
                        Toggle("打开时自动连播", isOn: $launchAutoNext).labelsHidden().tint(Color(uiColor: .systemGreen))
                            .accessibilityIdentifier("settings.launch.autonext")
                    }
                    .onChange(of: launchAutoNext) { _, _ in DYLaunchAutoNext.apply() }
                    DDSettingRow(icon: "text.bubble.fill", tint: DDSettingTint.orange, title: "看评论时",
                                 subtitle: commentPlayback.detail) {
                        Picker("看评论时", selection: $commentPlayback) {
                            ForEach(DYCommentPlayback.allCases) { Text($0.title).tag($0) }
                        }
                        .labelsHidden()
                        .accessibilityIdentifier("settings.commentPlayback")
                    }
                    DDSettingRow(icon: "pause.fill", tint: DDSettingTint.orange, title: "记住暂停状态",
                                 subtitle: remembersPause ? "暂停过的视频，划走再回来仍是暂停" : "划走再回来会自动继续播放") {
                        Toggle("记住暂停状态", isOn: $remembersPause).labelsHidden().tint(Color(uiColor: .systemGreen))
                            .accessibilityIdentifier("settings.rememberPause")
                    }
                    DDSettingRow(icon: "pip.enter", tint: DDSettingTint.orange, title: "离开应用时自动画中画") {
                        Toggle("离开应用时自动画中画", isOn: $autoPiP).labelsHidden().tint(Color(uiColor: .systemGreen))
                            .accessibilityIdentifier("settings.autoPip")
                    }
                } header: { Text("播放") }

                Section {
                    DDSettingRow(icon: "text.bubble.fill", tint: DDSettingTint.orange, title: "显示弹幕") {
                        Toggle("显示弹幕", isOn: $danmakuEnabled).labelsHidden().tint(Color(uiColor: .systemGreen))
                            .accessibilityIdentifier("douyin.danmaku.enabled")
                    }
                    NavigationLink {
                        DYDanmakuSettingsScreen()
                    } label: {
                        DDSettingRow(icon: "slider.horizontal.3", tint: DDSettingTint.orange, title: "弹幕设置",
                                     subtitle: "不透明度、字号、密度、屏蔽词") { EmptyView() }
                    }
                    .accessibilityIdentifier("settings.danmaku")
                } header: { Text("弹幕") }

                Section {
                    DDSettingRow(icon: "hand.draw.fill", tint: DDSettingTint.orange, title: "双指手势",
                                 subtitle: twoFingerExpanded ? nil : "上下左右四个方向可分别设置") {
                        DDFoldChevron(expanded: $twoFingerExpanded, id: "settings.twoFinger.expand")
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { withAnimation(DYMotion.select) { twoFingerExpanded.toggle() } }
                    if twoFingerExpanded {
                        DYTwoFingerSettingRow(dir: .up, symbol: "arrow.up", title: "双指上滑").padding(.leading, 16)
                        DYTwoFingerSettingRow(dir: .down, symbol: "arrow.down", title: "双指下滑").padding(.leading, 16)
                        DYTwoFingerSettingRow(dir: .left, symbol: "arrow.left", title: "双指左滑").padding(.leading, 16)
                        DYTwoFingerSettingRow(dir: .right, symbol: "arrow.right", title: "双指右滑").padding(.leading, 16)
                    }
                } header: { Text("手势") } footer: {
                    Text("在首页用两根手指滑动时触发。默认：上滑作者主页，下滑进出沉浸，左右滑切换分类。")
                }

                Section {
                    DDSettingRow(icon: "wand.and.stars", tint: DDSettingTint.blue, title: "推荐来源",
                                 subtitle: feedSource.detail) {
                        Picker("推荐来源", selection: $feedSource) {
                            ForEach(DYFeedSource.allCases) { Text($0.title).tag($0) }
                        }
                        .labelsHidden()
                        .accessibilityIdentifier("settings.feedSource")
                    }
                    DDSettingRow(icon: "iphone.gen3", tint: DDSettingTint.blue, title: DYPhoneTrial.title,
                                 subtitle: "实际来源：抖音手机端公开接口，不带登录，不是你账号的推荐。" + DYPhoneTrial.shared.status(base: feedSource.title)) {
                        Toggle(DYPhoneTrial.title, isOn: $phoneTrial).labelsHidden().tint(Color(uiColor: .systemGreen))
                            .accessibilityIdentifier("settings.phoneTrial")
                    }
                    NavigationLink { DYTasteScreen() } label: {
                        DDSettingRow(icon: "heart.text.square.fill", tint: DDSettingTint.blue, title: "我的喜好",
                                     subtitle: DYLocalFeed.shared.learned) { EmptyView() }
                    }
                    .accessibilityIdentifier("settings.taste")
                    NavigationLink { DYFeedStatsScreen() } label: {
                        DDSettingRow(icon: "chart.bar.fill", tint: DDSettingTint.blue, title: "推荐效果统计",
                                     subtitle: "看看推荐得准不准，可以导出") { EmptyView() }
                    }
                    .accessibilityIdentifier("settings.feedStats")
                    if feedSource == .local {
                        DDSettingRow(icon: "questionmark.bubble.fill", tint: DDSettingTint.blue, title: "刷推荐时问一问", subtitle: askRate.detail) {
                            Picker("刷推荐时问一问", selection: $askRate) {
                                ForEach(DYFeedAsk.Rate.allCases) { Text($0.title).tag($0) }
                            }
                            .labelsHidden()
                            .accessibilityIdentifier("settings.feedAsk")
                        }
                    }
                    DDSettingRow(icon: "sparkles.tv", tint: DDSettingTint.blue, title: "推荐跟着观看调整",
                                 subtitle: DYWatchReportStatus.shared.text.isEmpty ? "看完、点赞的会告诉抖音" : DYWatchReportStatus.shared.text) { EmptyView() }
                    DDSettingRow(icon: "rectangle.stack.badge.plus", tint: DDSettingTint.blue, title: feedSource == .local ? "短视频优先" : "混入短视频",
                                 subtitle: feedSource == .local ? shortMix.localDetail : shortMix == .off || DYShortMix.shared.status.isEmpty ? shortMix.detail : shortMix.detail + "。" + DYShortMix.shared.status) {
                        Picker("混入短视频", selection: $shortMix) {
                            ForEach(DYShortMixLevel.allCases) { Text($0.title).tag($0) }
                        }
                        .labelsHidden()
                        .accessibilityIdentifier("settings.shortMix")
                    }
                    if feedSource == .local {
                        DDSettingRow(icon: "arrow.up.to.line", tint: DDSettingTint.blue, title: "优先竖屏短视频", subtitle: DYTallShort.detail) {
                            Toggle("优先竖屏短视频", isOn: $tallShort).labelsHidden().tint(Color(uiColor: .systemGreen))
                                .accessibilityIdentifier("settings.tallShort")
                        }
                    }
                    DDSettingRow(icon: "photo.on.rectangle.angled", tint: DDSettingTint.blue, title: "推荐里放图文", subtitle: pictureMix.detail) {
                        Picker("推荐里放图文", selection: $pictureMix) {
                            ForEach(DYPictureMix.allCases) { Text($0.title).tag($0) }
                        }
                        .labelsHidden()
                        .accessibilityIdentifier("settings.pictureMix")
                    }
                    NavigationLink {
                        DYHashtagFilterScreen(currentTags: [], embedded: true)
                    } label: {
                        DDSettingRow(icon: "eye.slash.fill", tint: DDSettingTint.blue, title: "按关键词屏蔽视频") {
                            let n = DYHashtagFilter(rawValue: blockedHashtags).tags.count
                            Text(n == 0 ? "未设置" : "已屏蔽 \(n) 个").font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                    .accessibilityIdentifier("douyin.hashtags.manage")
                    DDSettingRow(icon: "rectangle.landscape.rotate", tint: DDSettingTint.blue, title: "横屏时只放横屏内容", subtitle: "横着拿或展开大屏时") {
                        Toggle("横屏时只放横屏内容", isOn: $landscapeOnly).labelsHidden().tint(Color(uiColor: .systemGreen))
                            .accessibilityIdentifier("douyin.landscape.only")
                    }
                    DDSettingRow(icon: "rectangle.portrait.fill", tint: DDSettingTint.blue, title: "竖屏时固定 70% 竖屏视频", subtitle: "关掉按抖音推荐原顺序") {
                        Toggle("竖屏时固定 70% 竖屏视频", isOn: $portraitMix).labelsHidden().tint(Color(uiColor: .systemGreen))
                            .accessibilityIdentifier("settings.portrait.mix")
                    }
                    DDSettingRow(icon: "dot.radiowaves.left.and.right", tint: DDSettingTint.blue, title: "推荐里插入直播间") {
                        Toggle("推荐里插入直播间", isOn: $feedLive).labelsHidden().tint(Color(uiColor: .systemGreen))
                            .accessibilityIdentifier("settings.feed.live")
                    }
                    DDSettingRow(icon: "megaphone.fill", tint: DDSettingTint.blue, title: "推荐里显示广告") {
                        Toggle("推荐里显示广告", isOn: $feedAds).labelsHidden().tint(Color(uiColor: .systemGreen))
                            .accessibilityIdentifier("settings.feed.ads")
                    }
                    DDSettingRow(icon: "cart.fill", tint: DDSettingTint.blue, title: "显示视频商品", subtitle: "带货视频上的小黄车") {
                        Toggle("显示视频商品（小黄车）", isOn: $feedProduct).labelsHidden().tint(Color(uiColor: .systemGreen))
                            .accessibilityIdentifier("settings.feed.product")
                    }
                } header: { Text("推荐") } footer: {
                    Text("「优先竖屏短视频」和「短视频优先」「固定 70% 竖屏」各管各的：短视频优先选「关」也照样加分；70% 是按方向算的，竖的图文也占名额，不等于竖屏短视频占 70%。\n\n「\(DYPhoneTrial.title)」拿到的是谁都能看的公开内容，条数不多，不会按你的喜好挑，也不会记进喜好或告诉你的账号。抖音随时可能关掉这个接口；重复、失败会自己停下，改放上面选的来源。\n\n抖音网页推荐几乎不给图文。App 会从你关注的人、喜欢的作者和相关推荐里找，不够时用你的账号在后台搜几次图文（一天最多 \(DYLocalFeed.searchesPerDay) 次，只在用本地推荐时），抖音的搜索记录里可能会出现这些词。")
                }

                Section {
                    DDSettingRow(icon: "bell.badge.fill", tint: DDSettingTint.red, title: "应用内私信通知", subtitle: "App 内收到私信时顶部弹横幅") {
                        Toggle("应用内私信通知", isOn: $dmNotifications).labelsHidden().tint(Color(uiColor: .systemGreen))
                            .accessibilityIdentifier("settings.dm.notify")
                    }
                    NavigationLink {
                        DYStreakSettingsScreen()
                    } label: {
                        DDSettingRow(icon: "flame.fill", tint: DDSettingTint.orange, title: "自动续火花",
                                     subtitle: "每天检查一次，今天还没聊过的会话才发") {
                            EmptyView()
                        }
                    }
                    .accessibilityIdentifier("settings.streak")
                } header: { Text("私信") }

                Section {
                    NavigationLink { DYCheckLogScreen() } label: {
                        DDSettingRow(icon: "stethoscope", tint: DDSettingTint.red, title: "登录诊断记录",
                                     subtitle: "老是要重新登录时，把记录导出来看原因") { EmptyView() }
                    }
                    .accessibilityIdentifier("settings.checkLog")
                } header: { Text("登录") }

                Section {
                    NavigationLink {
                        DYOfflineDownloadScreen(candidateSource: offlineCandidateSource, interactionBridge: offlineInteractionBridge)
                    } label: {
                        DDSettingRow(icon: "tray.and.arrow.down.fill", tint: DDSettingTint.green, title: "离线视频") { EmptyView() }
                    }
                    .accessibilityIdentifier("settings.cache.offline")
                    NavigationLink {
                        DYStorageScreen(onCleared: onCacheCleared)
                    } label: {
                        DDSettingRow(icon: "externaldrive.fill", tint: DDSettingTint.green, title: "储存空间", subtitle: "视频缓存、离线视频") {
                            if let cacheBytes {
                                Text(ByteCountFormatter.string(fromByteCount: cacheBytes, countStyle: .file))
                                    .font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                            } else {
                                ProgressView().controlSize(.small)
                            }
                        }
                    }
                    .accessibilityIdentifier("settings.storage")
                } header: { Text("存储") }

                Section {
                    NavigationLink { FCFeedbackScreen() } label: {
                        DDSettingRow(icon: "exclamationmark.bubble.fill", tint: DDSettingTint.blue, title: "问题反馈", subtitle: "遇到 Bug 或有建议，告诉开发者") { EmptyView() }
                    }
                    .accessibilityIdentifier("settings.feedback")
                    NavigationLink { FCMyFeedbackScreen() } label: {
                        DDSettingRow(icon: "tray.full.fill", tint: DDSettingTint.blue, title: "我的反馈",
                                     subtitle: feedback.unreadCount > 0 ? "有 \(feedback.unreadCount) 条新进度" : nil) {
                            if feedback.unreadCount > 0 {
                                Text("\(feedback.unreadCount)").font(.caption.weight(.bold).monospacedDigit()).foregroundStyle(.white)
                                    .frame(minWidth: 20, minHeight: 20).background(accent, in: Capsule())
                            } else if feedback.records.count > 0 {
                                Text("\(feedback.records.count)").font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .accessibilityIdentifier("settings.myFeedback")
                    NavigationLink { ODNoticesScreen(accent: accent) } label: {
                        DDSettingRow(icon: "bell.badge.fill", tint: DDSettingTint.blue, title: "通知",
                                     subtitle: notices.unread > 0 ? "有 \(notices.unread) 条新通知" : "新功能、使用教程") {
                            if notices.unread > 0 {
                                Text("\(notices.unread)").font(.caption.weight(.bold).monospacedDigit()).foregroundStyle(.white)
                                    .frame(minWidth: 20, minHeight: 20).background(Color.red, in: Capsule())
                            }
                        }
                    }
                    .accessibilityIdentifier("settings.notices")
                } header: { Text("反馈与通知") }

                Section {
                    NavigationLink {
                        DDAboutScreen()
                    } label: {
                        DDSettingRow(icon: "info.circle.fill", tint: DDSettingTint.gray, title: "关于抖音网页版") {
                            Text("v\(DDUpdateChecker.currentVersion)").font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                        }
                    }
                    .accessibilityIdentifier("douyin.about.entry")
                } header: { Text("关于") }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(Color(uiColor: .systemGroupedBackground))
            // 苹果设置同款：菜单当前值灰色，开关绿色
            .tint(.secondary)
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }.accessibilityIdentifier("settings.done")
                }
            }
            .task { await loadCacheSize() }
        }
    }

    /// 只算缓存（视频 + 离线 + 图片 + 网页数据），不含 App 本体
    private func loadCacheSize() async {
        guard let u = try? await DYStorageFiles.shared.scan() else { return }
        cacheBytes = [.video, .offline, .images, .web].reduce(Int64(0)) { $0 + (u.categories[$1] ?? 0) }
    }
}

/// 设置图标块只用这 5 个系统色（苹果设置同款），按分组定色，不一行一个色
enum DDSettingTint {
    static let gray = Color(uiColor: .systemGray)
    static let blue = Color(uiColor: .systemBlue)
    static let orange = Color(uiColor: .systemOrange)
    static let green = Color(uiColor: .systemGreen)
    static let red = Color(uiColor: .systemRed)
}

/// 设置行：苹果「设置」同款 29pt 渐变圆角图标块（白图标）+ 标题 / 小字说明 + 右侧控件（与 GuoDuo 同款）。
/// `tint` 只传 DDSettingTint 这 5 个色，同一分组用同一色。
struct DDSettingRow<Trailing: View>: View {
    let icon: String
    let tint: Color
    let title: String
    var subtitle: String? = nil
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(.white)
                .frame(width: 29, height: 29)
                .background(tint.gradient, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body).foregroundStyle(.primary).layoutPriority(1)
                if let subtitle { Text(subtitle).font(.footnote).foregroundStyle(.secondary) }
            }
            Spacer(minLength: 8)
            trailing()
        }
        .padding(.vertical, 2)
    }
}

/// 折叠行右侧的展开箭头：收起朝右，展开朝下
struct DDFoldChevron: View {
    @Binding var expanded: Bool
    let id: String
    var body: some View {
        Button { withAnimation(DYMotion.select) { expanded.toggle() } } label: {
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.tertiary)
                .rotationEffect(.degrees(expanded ? 90 : 0))
                .frame(width: 28, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(expanded ? "收起" : "展开")
        .accessibilityIdentifier(id)
    }
}

/// 关于：版本、本版更新内容、开源仓库
struct DDAboutScreen: View {
    @Environment(\.appTheme) private var theme
    @Environment(\.colorScheme) private var scheme
    @Environment(\.openURL) private var openURL
    @State private var showNotes = false

    var body: some View {
        List {
            Section {
                VStack(spacing: 8) {
                    Image("FamilyDouDuo").resizable().scaledToFill()
                        .frame(width: 72, height: 72)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    Text("抖音网页版").font(.title2.weight(.bold))
                    Text("版本 \(DDAppVersion.display)")
                        .font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
                        .accessibilityIdentifier("douyin.about.version")
                }
                .frame(maxWidth: .infinity).padding(.vertical, 8)
                .listRowBackground(Color.clear)
            }
            // 关注我们 / 我们的其他 App 等：内容从官网 oneduo.app/about/about.json 拉
            ODAboutSections(app: "douduo")
            Section {
                Button { showNotes = true } label: {
                    DDSettingRow(icon: "sparkles", tint: DDSettingTint.blue, title: "本版更新内容") { link }
                }
                .accessibilityIdentifier("douyin.about.notes")
                Button { openURL(DDUpdateChecker.repoURL) } label: {
                    DDSettingRow(icon: "chevron.left.forwardslash.chevron.right", tint: DDSettingTint.gray, title: "抖多开源仓库",
                                 subtitle: DDUpdateChecker.repo) { link }
                }
                .accessibilityIdentifier("douyin.about")
            } header: { Text("版本") }
        }
        .scrollContentBackground(.hidden)
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle("关于")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showNotes) {
            DDReleaseNotesSheet(mode: .whatsNew(DDUpdateChecker.currentVersion))
        }
    }

    private var link: some View {
        Image(systemName: "arrow.up.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
    }
}

/// 「更多」菜单里的设置入口：点一下打开完整设置页（不再是层层子菜单）。
struct DYSettingsButton: View {
    @Environment(\.dyOpenSettings) private var open
    var body: some View {
        if let open {
            Button("设置", systemImage: "gearshape") { open() }
                .accessibilityIdentifier("douyin.settings")
        }
    }
}

extension EnvironmentValues {
    @Entry var dyOpenSettings: (() -> Void)? = nil
}


/// 双指手势设置行：一个方向一行，选这个方向触发的动作（存 UserDefaults，首页下次手势起生效）。
private struct DYTwoFingerSettingRow: View {
    let dir: DYTwoFingerSwipe.Direction
    let symbol: String
    let title: String
    @AppStorage private var choice: String

    init(dir: DYTwoFingerSwipe.Direction, symbol: String, title: String) {
        self.dir = dir
        self.symbol = symbol
        self.title = title
        _choice = AppStorage(wrappedValue: DYTwoFingerSwipe.Choice.standard.rawValue, DYTwoFingerSwipe.storageKey(dir))
    }

    var body: some View {
        DDSettingRow(icon: symbol, tint: DDSettingTint.orange, title: title) {
            Picker(title, selection: $choice) {
                ForEach(DYTwoFingerSwipe.Choice.allCases) { c in
                    Text(c.title).tag(c.rawValue)
                }
            }
            .labelsHidden()
            .accessibilityIdentifier("settings.twoFinger.\(dir)")
        }
    }
}

/// 设置 → 胶囊大小：点一下关掉设置回到首页，屏幕中间出调节滑块，直接看首页上的真胶囊变大变小
struct DYCapsuleSizeRow: View {
    @Environment(\.dismiss) private var dismiss
    @State private var size = DYCapsuleSize.shared

    var body: some View {
        Button {
            dismiss()
            // 等设置页收下去再出滑块
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                withAnimation(DYMotion.select) { size.adjusting = true }
            }
        } label: {
            DDSettingRow(icon: "plus.magnifyingglass", tint: DDSettingTint.gray, title: "胶囊大小",
                         subtitle: size.user > 0 ? "已手动调整" : (DYDuoMetrics.isDuoHardware ? "自动：展开内屏时放大" : "自动")) {
                Image(systemName: "chevron.forward").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("settings.capsuleSize")
    }
}

/// 首页中间的胶囊大小滑块（挂在 App 根视图上，设置页关掉后浮在首页正中）
struct DYCapsuleSizeAdjuster: ViewModifier {
    @State private var size = DYCapsuleSize.shared

    func body(content: Content) -> some View {
        content.overlay {
            if size.adjusting {
                ZStack {
                    // 点空白处也算完成
                    Color.black.opacity(0.001).ignoresSafeArea()
                        .onTapGesture { close() }
                    panel
                        .transition(.scale(scale: 0.9).combined(with: .opacity))
                }
            }
        }
    }

    private var panel: some View {
        VStack(spacing: 14) {
            Text("胶囊大小").font(.headline).foregroundStyle(.white)
            HStack(spacing: 12) {
                Image(systemName: "capsule.portrait").font(.footnote).foregroundStyle(.white.opacity(0.7))
                Slider(value: Binding(get: { size.value },
                                      set: { size.user = ($0 * 20).rounded() / 20 }),
                       in: DYCapsuleSize.range, step: 0.05)
                    .tint(.white)
                    .accessibilityIdentifier("capsuleSize.slider")
                Image(systemName: "capsule.portrait").font(.title2).foregroundStyle(.white.opacity(0.7))
            }
            HStack(spacing: 12) {
                Button("恢复自动") { withAnimation(DYMotion.fade) { size.user = 0 } }
                    .buttonStyle(.bordered).tint(.white)
                    .disabled(size.user == 0)
                    .accessibilityIdentifier("capsuleSize.auto")
                Button("完成") { close() }
                    .buttonStyle(.borderedProminent).tint(.white).foregroundStyle(.black)
                    .accessibilityIdentifier("capsuleSize.done")
            }
            .font(.subheadline.weight(.semibold))
        }
        .padding(20)
        .frame(maxWidth: 320)
        .glassEffect(.regular.tint(Color.black.opacity(0.55)), in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        .environment(\.colorScheme, .dark)
        .padding(.horizontal, 40)
        .sensoryFeedback(.selection, trigger: size.value)
    }

    private func close() {
        withAnimation(DYMotion.fade) { size.adjusting = false }
    }
}
