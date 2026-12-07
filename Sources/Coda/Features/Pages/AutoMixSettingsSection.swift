#if os(macOS)
import SwiftUI

struct AutoMixSettingsSection: View {
    @EnvironmentObject private var settings: SettingsManager

    var body: some View {
        Section("AutoMix") {
            Toggle("AutoMix", isOn: $settings.automixEnabled)
            Text("让歌曲丝滑衔接，让听感更流畅")
                .font(Theme.Typography.caption)
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: Theme.Spacing.tight) {
                HStack {
                    Text("普通交叉淡出")
                    Spacer()
                    Text(settings.automixCrossfadeSeconds == 0
                         ? String(localized: "关闭")
                         : String(format: String(localized: "%d 秒"), settings.automixCrossfadeSeconds))
                        .foregroundStyle(.secondary)
                }
                Slider(
                    value: Binding(
                        get: { Double(settings.automixCrossfadeSeconds) },
                        set: { settings.automixCrossfadeSeconds = Int($0.rounded()) }
                    ),
                    in: 0...12,
                    step: 1
                )
                .accessibilityLabel("普通交叉淡出")
                Text("智能过渡关闭时使用固定淡出时长；设为关闭则保持无缝衔接。")
                    .font(Theme.Typography.caption)
                    .foregroundStyle(.secondary)
            }
            if settings.automixEnabled {
                Picker("分析调度偏好", selection: $settings.automixAnalysisPriority) {
                    ForEach(AutoMixAnalysisPriority.allCases) { priority in
                        Text(priority.displayName).tag(priority)
                    }
                }
                Text("仅调整音频分析任务的调度优先级，不改变转场算法或音质。")
                    .font(Theme.Typography.caption)
                    .foregroundStyle(.secondary)
                Toggle("自动过渡", isOn: $settings.automixTransitionsEnabled)
                Toggle(isOn: $settings.automixOrderEnabled) {
                    VStack(alignment: .leading, spacing: Theme.Spacing.tight) {
                        Text("智能顺序")
                        Text("按歌曲契合度排序，会增加网络用量。")
                            .font(Theme.Typography.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .accessibilityLabel("智能顺序")
                .accessibilityHint("按歌曲契合度排序，会增加网络用量。")
                Toggle("响度均衡", isOn: $settings.loudnessCompensationEnabled)
            }
        }
    }
}
#endif
