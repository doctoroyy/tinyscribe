import SwiftUI

// MARK: - Transcript Segment Row

/// One dialogue segment. Receives a plain isActive flag so that playback progress ticks never
/// invalidate it; only the row that becomes active / inactive is re-rendered when the segment changes.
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

        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                if let speakerName, let speakerID = segment.speakerID {
                    Button {
                        TSHaptics.impact(.light)
                        onRenameSpeaker(speakerID, speakerName)
                    } label: {
                        HStack(spacing: 6) {
                            Text(SpeakerColors.initials(for: speakerName))
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 24, height: 24)
                                .background(speakerColor, in: Circle())

                            Text(speakerName)
                                .font(.caption.weight(.bold))
                                .foregroundStyle(speakerColor)
                        }
                    }
                    .buttonStyle(.plain)
                }

                Text("\(TranscriptExporter.formatClock(segment.startTime)) - \(TranscriptExporter.formatClock(segment.endTime))")
                    .font(.caption2.weight(.medium).monospacedDigit())
                    .foregroundStyle(isActive ? TSTheme.aiIndigo : TSTheme.inkTertiary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(
                        Capsule().fill(isActive ? TSTheme.aiIndigo.opacity(0.14) : TSTheme.surfaceSecondary)
                    )

                Spacer()

                if isActive {
                    Image(systemName: "waveform")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(TSTheme.aiIndigo)
                }
            }

            Button {
                if hasAudio {
                    TSHaptics.impact(.light)
                    onSeek(segment.startTime)
                }
            } label: {
                Text(segment.text)
                    .font(.system(size: 16))
                    .foregroundStyle(TSTheme.inkPrimary)
                    .lineSpacing(5)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: TSTheme.radiusSmall, style: .continuous)
                .fill(isActive ? AnyShapeStyle(TSTheme.aiIndigo.opacity(0.09)) : AnyShapeStyle(TSTheme.cardSurfaceGradient))
        )
        .overlay(
            RoundedRectangle(cornerRadius: TSTheme.radiusSmall, style: .continuous)
                .strokeBorder(isActive ? TSTheme.aiIndigo.opacity(0.45) : TSTheme.border, lineWidth: isActive ? 1.3 : 0.8)
        )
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
