import ActivityKit
import SwiftUI
import WidgetKit

/// 2.0 暖炭黑 + 朱红点缀的克制设计（无渐变、无冷色冲突）。
private enum LiveActivityPalette {
    /// #121110 暖炭黑背景
    static let background = Color(red: 18 / 255, green: 17 / 255, blue: 16 / 255)
    /// #FF564A 深色环境朱红（录音主色）
    static let record = Color(red: 255 / 255, green: 86 / 255, blue: 74 / 255)
    /// #A8A29E 暖石次级文字 / 暂停态点缀
    static let pausedTint = Color(red: 168 / 255, green: 162 / 255, blue: 158 / 255)
    /// #F5F2EE 暖纸白主文字
    static let primaryText = Color(red: 245 / 255, green: 242 / 255, blue: 238 / 255)
    static let secondaryText = Color(red: 168 / 255, green: 162 / 255, blue: 158 / 255)
}

private struct RecordingTimerText: View {
    let state: RecordingActivityAttributes.ContentState

    var body: some View {
        if state.isPaused {
            Text(state.formattedElapsed)
                .monospacedDigit()
        } else {
            Text(timerInterval: state.timerStartDate...Date.distantFuture, countsDown: false)
                .monospacedDigit()
                .multilineTextAlignment(.trailing)
        }
    }
}

private struct RecordingStatusDot: View {
    let isPaused: Bool
    var size: CGFloat = 8

    var body: some View {
        Circle()
            .fill(isPaused ? LiveActivityPalette.pausedTint : LiveActivityPalette.record)
            .frame(width: size, height: size)
    }
}

struct TinyScribeRecordingLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: RecordingActivityAttributes.self) { context in
            HStack(spacing: 12) {
                RecordingStatusDot(isPaused: context.state.isPaused, size: 8)

                VStack(alignment: .leading, spacing: 3) {
                    Text("声记 TinyScribe")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(LiveActivityPalette.primaryText)
                    Text(context.state.statusText)
                        .font(.caption)
                        .foregroundStyle(LiveActivityPalette.secondaryText)
                }

                Spacer(minLength: 8)

                RecordingTimerText(state: context.state)
                    .font(.system(size: 24, weight: .medium))
                    .foregroundStyle(LiveActivityPalette.primaryText)
                    .frame(maxWidth: 120, alignment: .trailing)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 16)
            .activityBackgroundTint(LiveActivityPalette.background)
            .activitySystemActionForegroundColor(LiveActivityPalette.primaryText)
            .widgetURL(RecordingActivityAttributes.recordingURL)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    HStack(spacing: 6) {
                        RecordingStatusDot(isPaused: context.state.isPaused, size: 8)
                        Text(context.state.statusText)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(LiveActivityPalette.primaryText)
                    }
                }
                DynamicIslandExpandedRegion(.trailing) {
                    RecordingTimerText(state: context.state)
                        .font(.system(size: 20, weight: .medium))
                        .foregroundStyle(LiveActivityPalette.primaryText)
                        .frame(maxWidth: 100, alignment: .trailing)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    Link(destination: RecordingActivityAttributes.recordingURL) {
                        HStack {
                            Label("声记 · 端侧离线转写", systemImage: "lock.fill")
                                .foregroundStyle(LiveActivityPalette.secondaryText)
                            Spacer()
                            Text("回到录音")
                                .fontWeight(.semibold)
                                .foregroundStyle(LiveActivityPalette.record)
                        }
                        .font(.caption)
                        .padding(.top, 4)
                    }
                }
            } compactLeading: {
                HStack(spacing: 4) {
                    RecordingStatusDot(isPaused: context.state.isPaused, size: 7)
                    Image(systemName: context.state.isPaused ? "pause.fill" : "waveform")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(context.state.isPaused ? LiveActivityPalette.pausedTint : LiveActivityPalette.record)
                }
                .accessibilityLabel(context.state.statusText)
            } compactTrailing: {
                RecordingTimerText(state: context.state)
                    .font(.caption.weight(.medium))
                    .monospacedDigit()
                    .foregroundStyle(LiveActivityPalette.primaryText)
                    .frame(width: 52, alignment: .trailing)
            } minimal: {
                if context.state.isPaused {
                    Image(systemName: "pause.fill")
                        .foregroundStyle(LiveActivityPalette.pausedTint)
                        .accessibilityLabel(context.state.statusText)
                } else {
                    RecordingStatusDot(isPaused: false, size: 8)
                        .accessibilityLabel(context.state.statusText)
                }
            }
            .widgetURL(RecordingActivityAttributes.recordingURL)
            .keylineTint(context.state.isPaused ? LiveActivityPalette.pausedTint : LiveActivityPalette.record)
        }
    }
}

@main
struct TinyScribeLiveActivityBundle: WidgetBundle {
    var body: some Widget {
        TinyScribeRecordingLiveActivity()
    }
}
