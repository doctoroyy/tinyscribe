import ActivityKit
import SwiftUI
import WidgetKit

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
            HStack(spacing: 14) {
                Image(systemName: context.state.isPaused ? "pause.circle.fill" : "waveform.circle.fill")
                    .font(.system(size: 36))
                    .foregroundStyle(context.state.isPaused ? Color.orange : Color.red)
                VStack(alignment: .leading, spacing: 4) {
                    Text("声记 TinyScribe")
                        .font(.headline)
                    Text(context.state.statusText)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                RecordingTimerText(state: context.state)
                    .font(.title2.weight(.semibold))
                    .frame(maxWidth: 120, alignment: .trailing)
            }
            .padding(16)
            .foregroundStyle(.white)
            .activityBackgroundTint(Color.black.opacity(0.85))
            .activitySystemActionForegroundColor(.white)
            .widgetURL(RecordingActivityAttributes.recordingURL)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label(context.state.statusText, systemImage: context.state.isPaused ? "pause.fill" : "mic.fill")
                        .foregroundStyle(context.state.isPaused ? Color.orange : Color.red)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    RecordingTimerText(state: context.state)
                        .font(.title3.weight(.semibold))
                        .frame(maxWidth: 100, alignment: .trailing)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    Link(destination: RecordingActivityAttributes.recordingURL) {
                        HStack {
                            Text("声记 TinyScribe · 端侧离线转录")
                            Spacer()
                            Text("返回应用")
                        }
                        .font(.caption)
                    }
                }
            } compactLeading: {
                Image(systemName: context.state.isPaused ? "pause.fill" : "mic.fill")
                    .foregroundStyle(context.state.isPaused ? Color.orange : Color.red)
                    .accessibilityLabel(context.state.statusText)
            } compactTrailing: {
                RecordingTimerText(state: context.state)
                    .font(.caption2.weight(.semibold))
                    .frame(width: 52, alignment: .trailing)
            } minimal: {
                Image(systemName: context.state.isPaused ? "pause.fill" : "waveform")
                    .foregroundStyle(context.state.isPaused ? Color.orange : Color.red)
                    .accessibilityLabel(context.state.statusText)
            }
            .widgetURL(RecordingActivityAttributes.recordingURL)
            .keylineTint(context.state.isPaused ? Color.orange : Color.red)
        }
    }
}

@main
struct TinyScribeLiveActivityBundle: WidgetBundle {
    var body: some Widget {
        TinyScribeRecordingLiveActivity()
    }
}
