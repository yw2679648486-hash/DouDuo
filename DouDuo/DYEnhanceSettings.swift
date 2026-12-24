import SwiftUI

/// 设置 → 画质增强：超分和插帧
struct DYEnhanceSettingSection: View {
    @AppStorage(DYVideoEnhance.upscaleKey) private var upscales = false
    @AppStorage(DYVideoEnhance.interpolateKey) private var interpolates = false
    @State private var status = ""

    var body: some View {
        Section {
            DDSettingRow(icon: "sparkles.tv", tint: DDSettingTint.blue, title: "超分",
                         subtitle: DYFrameProcessors.upscaleSupported
                            ? "720p 及以下用系统的神经网络放大，更高清晰度用 MetalFX"
                            : "用 MetalFX 放大并锐化，看低清视频时更清楚") {
                Toggle("超分", isOn: $upscales).labelsHidden().tint(Color(uiColor: .systemGreen))
                    .accessibilityIdentifier("settings.upscale")
            }
            DDSettingRow(icon: "film.stack", tint: DDSettingTint.blue, title: "插帧",
                         subtitle: DYFrameProcessors.interpolationSupported
                            ? "把每秒 20–45 帧的视频补成两倍，动作更连贯"
                            : "这台设备的系统不支持") {
                Toggle("插帧", isOn: $interpolates).labelsHidden().tint(Color(uiColor: .systemGreen))
                    .disabled(!DYFrameProcessors.interpolationSupported)
                    .accessibilityIdentifier("settings.interpolate")
            }
        } header: { Text("画质增强") } footer: {
            VStack(alignment: .leading, spacing: 4) {
                Text("会多耗电、多发热。手机发烫、低电量模式、画中画、HDR 视频和直播时自动不用；算不过来也会自动停。")
                if (upscales || interpolates), !status.isEmpty { Text("最近一条视频：" + status) }
            }
        }
        .onAppear { status = DYVideoEnhancer.shared.status }
    }
}
