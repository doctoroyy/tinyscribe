import ActivityKit
import SwiftUI
import WidgetKit

private enum LiveActivityPalette {
    static let studioBG = Color(red: 0.055, green: 0.059, blue: 0.071)
    static let recordRed = Color(red: 1.0, green: 0.310, blue: 0.271)
    static let pausedAmber = Color(red: 0.961, green: 0.620, blue: 0.043)
    static let aiIndigo = Color(red: 0.486, green: 0.361, blue: 1.0)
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

struct TinyScribeRecordingLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: RecordingActivityAttributes.self) { context in
            let tint = context.state.isPaused ? LiveActivityPalette.pausedAmber : LiveActivityPalette.recordRed
            HStack(spacing: 14) {
                ZStack {
                    Circle()
                        .fill(tint.opacity(0.18))
                        .frame(width: 44, height: 44)
                    Image(systemName: context.state.isPaused ? "pause.fill" : "waveform")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(tint)
                }

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(tint)
                            .frame(width: 7, height: 7)
                        Text("声记 TinyScribe")
                            .font(.subheadline.weight(.semibold))
                    }
                    Text(context.state.statusText)
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.72))
                }

                Spacer()

                RecordingTimerText(state: context.state)
                    .font(.system(size: 24, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
                    .frame(maxWidth: 120, alignment: .trailing)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 16)
            .foregroundStyle(.white)
            .activityBackgroundTint(LiveActivityPalette.studioBG.opacity(0.94))
            .activitySystemActionForegroundColor(.white)
            .widgetURL(RecordingActivityAttributes.recordingURL)
        } dynamicIsland: { context in
            let tint = context.state.isPaused ? LiveActivityPalette.pausedAmber : LiveActivityPalette.recordRed
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(tint)
                            .frame(width: 8, height: 8)
                        Text(context.state.statusText)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(tint)
                    }
                }
                DynamicIslandExpandedRegion(.trailing) {
                    RecordingTimerText(state: context.state)
                        .font(.system(size: 20, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white)
                        .frame(maxWidth: 100, alignment: .trailing)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    Link(destination: RecordingActivityAttributes.recordingURL) {
                        HStack {
                            Label("声记 · 端侧离线转写", systemImage: "lock.shield.fill")
                                .foregroundStyle(.white.opacity(0.78))
                            Spacer()
                            Text("回到录音台")
                                .fontWeight(.semibold)
                                .foregroundStyle(LiveActivityPalette.aiIndigo)
                        }
                        .font(.caption)
                        .padding(.top, 4)
                    }
                }
            } compactLeading: {
                HStack(spacing: 4) {
                    Circle()
                        .fill(tint)
                        .frame(width: 6, height: 6)
                    Image(systemName: context.state.isPaused ? "pause.fill" : "waveform")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(tint)
                }
                .accessibilityLabel(context.state.statusText)
            } compactTrailing: {
                RecordingTimerText(state: context.state)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(width: 52, alignment: .trailing)
            } minimal: {
                Image(systemName: context.state.isPaused ? "pause.fill" : "waveform")
                    .foregroundStyle(tint)
                    .accessibilityLabel(context.state.statusText)
            }
            .widgetURL(RecordingActivityAttributes.recordingURL)
            .keylineTint(tint)
        }
    }
}

@main
struct TinyScribeLiveActivityBundle: WidgetBundle {
    var body: some Widget {
        TinyScribeRecordingLiveActivity()
    }
}
