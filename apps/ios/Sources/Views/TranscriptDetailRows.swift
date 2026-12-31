import SwiftUI

// MARK: - Transcript Segment Row

/// One continuous book-style transcript paragraph. Receives a plain `isActive` flag so that
/// high-frequency playback ticks never invalidate rows; only the row entering or leaving the
/// active state re-renders when the active segment changes.
struct TranscriptSegmentRow: View, Equatable {
    let segment: TranscriptSegment
    let isActive: Bool
    let speakerColor: Color
    let hasAudio: Bool
    let onSeek: (Double) -> Void
    let onRenameSpeaker: (String, String) -> Void

    static func == (lhs: TranscriptSegmentRow, rhs: TranscriptSegmentRow) -> Bool {
        lhs.isActive == rhs.isActive
            && lhs.hasAudio == rhs.hasAudio
            && lhs.speakerColor == rhs.speakerColor
            && lhs.segment == rhs.segment
    }

    var body: some View {
        let speakerName = segment.speakerLabel?.isEmpty == false ? segment.speakerLabel! : nil

        HStack(alignment: .top, spacing: 12) {
            // Subtle 2pt vertical reading indicator on the left edge when active
            RoundedRectangle(cornerRadius: 1, style: .continuous)
                .fill(isActive ? TSTheme.aiIndigo : Color.clear)
                .frame(width: 2)
                .padding(.vertical, 3)

            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 8) {
                    if let speakerName, let speakerID = segment.speakerID {
                        Button {
                            TSHaptics.impact(.light)
                            onRenameSpeaker(speakerID, speakerName)
                        } label: {
                            HStack(spacing: 6) {
                                Circle()
                                    .fill(speakerColor)
                                    .frame(width: 6, height: 6)
                                Text(speakerName)
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(TSTheme.inkSecondary)
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("重命名说话人 \(speakerName)")
                    }

                    if hasAudio {
                        Button {
                            TSHaptics.impact(.light)
                            onSeek(segment.startTime)
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: isActive ? "waveform" : "play.fill")
                                    .font(.system(size: 9, weight: .semibold))
                                Text(TranscriptExporter.formatClock(segment.startTime))
                                    .font(.system(size: 12, weight: isActive ? .medium : .regular).monospacedDigit())
                            }
                            .foregroundStyle(isActive ? TSTheme.aiIndigo : TSTheme.inkTertiary)
                            .padding(.vertical, 2)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("跳转到 \(TranscriptExporter.formatClock(segment.startTime)) 播放")
                    } else {
                        Text(TranscriptExporter.formatClock(segment.startTime))
                            .font(.system(size: 12).monospacedDigit())
                            .foregroundStyle(TSTheme.inkTertiary)
                    }

                    Spacer(minLength: 0)
                }

                // Selectable body text (not wrapped in a Button so users can freely select & copy)
                Text(segment.text)
                    .font(.system(size: 16))
                    .foregroundStyle(TSTheme.inkPrimary)
                    .lineSpacing(6)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
            }
        }
        .padding(.vertical, 10)
    }
}

/// Splits long transcript text into paragraph-sized chunks so the comparison / fallback views can be
/// rendered lazily instead of laying out one enormous Text view.
public enum TranscriptParagraphSplitter {
    public static let targetChunkLength = 420

    public static func split(_ text: String, targetLength: Int = targetChunkLength) -> [String] {
        var result: [String] = []
        for rawLine in text.split(whereSeparator: { $0.isNewline }) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            if line.count <= targetLength {
                result.append(line)
                continue
            }
            // Very long paragraph without line breaks: cut at sentence punctuation near the target length.
            var current = ""
            var count = 0
            for ch in line {
                current.append(ch)
                count += 1
                let isSentenceEnd = "。！？!?；;".contains(ch)
                if (count >= targetLength && isSentenceEnd) || count >= targetLength * 2 {
                    result.append(current)
                    current = ""
                    count = 0
                }
            }
            if !current.isEmpty { result.append(current) }
        }
        return result
    }
}
