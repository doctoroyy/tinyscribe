import ActivityKit
import SwiftUI
import WidgetKit

/// 90/8/2 规范：黑底 + 中性文字，录音点使用纯正系统红，次强调使用墨蓝；不使用任何渐变。
private enum LiveActivityPalette {
    static let background = Color.black
    /// #FF453A（深色环境的系统红）
    static let record = Color(red: 1.0, green: 69 / 255, blue: 58 / 255)
    /// #8FA8D6 墨蓝（深色变体），用于暂停状态与次级动作
    static let accent = Color(red: 143 / 255, green: 168 / 255, blue: 214 / 255)
    static let secondaryText = Color.white.opacity(0.64)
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
            .fill(isPaused ? LiveActivityPalette.accent : LiveActivityPalette.record)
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
                        .foregroundStyle(.white)
                    Text(context.state.statusText)
                        .font(.caption)
                        .foregroundStyle(LiveActivityPalette.secondaryText)
                }

                Spacer(minLength: 8)

                RecordingTimerText(state: context.state)
                    .font(.system(size: 24, weight: .medium))
                    .foregroundStyle(.white)
                    .frame(maxWidth: 120, alignment: .trailing)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 16)
            .activityBackgroundTint(LiveActivityPalette.background)
            .activitySystemActionForegroundColor(.white)
            .widgetURL(RecordingActivityAttributes.recordingURL)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    HStack(spacing: 6) {
                        RecordingStatusDot(isPaused: context.state.isPaused, size: 8)
                        Text(context.state.statusText)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                    }
                }
                DynamicIslandExpandedRegion(.trailing) {
                    RecordingTimerText(state: context.state)
                        .font(.system(size: 20, weight: .medium))
                        .foregroundStyle(.white)
                        .frame(maxWidth: 100, alignment: .trailing)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    Link(destination: RecordingActivityAttributes.recordingURL) {
                        HStack {
                            Label("声记 · 端侧离线转写", systemImage: "lock.fill")
                                .foregroundStyle(LiveActivityPalette.secondaryText)
                            Spacer()
                            Text("回到录音台")
                                .fontWeight(.semibold)
                                .foregroundStyle(LiveActivityPalette.accent)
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
                        .foregroundStyle(context.state.isPaused ? LiveActivityPalette.accent : LiveActivityPalette.record)
                }
                .accessibilityLabel(context.state.statusText)
            } compactTrailing: {
                RecordingTimerText(state: context.state)
                    .font(.caption.weight(.medium))
                    .monospacedDigit()
                    .foregroundStyle(.white)
                    .frame(width: 52, alignment: .trailing)
            } minimal: {
                if context.state.isPaused {
                    Image(systemName: "pause.fill")
                        .foregroundStyle(LiveActivityPalette.accent)
                        .accessibilityLabel(context.state.statusText)
                } else {
                    RecordingStatusDot(isPaused: false, size: 8)
                        .accessibilityLabel(context.state.statusText)
                }
            }
            .widgetURL(RecordingActivityAttributes.recordingURL)
            .keylineTint(context.state.isPaused ? LiveActivityPalette.accent : LiveActivityPalette.record)
        }
    }
}

@main
struct TinyScribeLiveActivityBundle: WidgetBundle {
    var body: some Widget {
        TinyScribeRecordingLiveActivity()
    }
}
