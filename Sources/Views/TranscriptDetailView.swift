import SwiftUI
import UIKit

struct TranscriptDetailView: View {
    let transcriptStore: TranscriptStore
    @State private var record: TranscriptRecord
    @State private var playback = AudioPlaybackService()
    @State private var isEditing = false
    @State private var copiedToast = false
    @State private var exportItemURL: URL?
    @State private var showShareSheet = false

    private let rates: [Float] = [0.75, 1.0, 1.25, 1.5, 2.0]

    init(record: TranscriptRecord, transcriptStore: TranscriptStore) {
        self.transcriptStore = transcriptStore
        self._record = State(initialValue: record)
    }

    var body: some View {
        VStack(spacing: 0) {
            if isEditing {
                Form {
                    Section("标题") {
                        TextField("转录标题", text: $record.title)
                    }
                    Section("正文") {
                        TextEditor(text: $record.fullText)
                            .frame(minHeight: 280)
                    }
                    Section("备注") {
                        TextEditor(text: $record.notes)
                            .frame(minHeight: 80)
                    }
                }
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        headerMeta
                        if !record.segments.isEmpty {
                            ForEach(record.segments) { segment in
                                segmentRow(segment)
                            }
                        } else {
                            Text(record.fullText.isEmpty ? "（无识别文本）" : record.fullText)
                                .font(.body)
                                .textSelection(.enabled)
                                .padding()
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
                        }
                    }
                    .padding()
                }
                .background(Color(.systemGroupedBackground))
            }

            if let _ = transcriptStore.audioURL(for: record) {
                audioPlayerBar
            }
        }
        .navigationTitle(isEditing ? "编辑转录" : record.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    if isEditing {
                        transcriptStore.save(record)
                    }
                    isEditing.toggle()
                } label: {
                    Text(isEditing ? "完成" : "编辑")
                }

                if !isEditing {
                    Menu {
                        Button {
                            UIPasteboard.general.string = record.fullText
                            copiedToast = true
                            DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { copiedToast = false }
                        } label: {
                            Label("复制全文", systemImage: "doc.on.doc")
                        }

                        Divider()

                        ForEach(ExportFormat.allCases) { format in
                            Button {
                                if let url = try? TranscriptExporter.writeTemporaryFile(for: record, format: format) {
                                    exportItemURL = url
                                    showShareSheet = true
                                }
                            } label: {
                                Label("导出为 \(format.rawValue)", systemImage: "square.and.arrow.up")
                            }
                        }
                    } label: {
                        Image(systemName: "square.and.arrow.up")
                    }
                }
            }
        }
        .overlay(alignment: .top) {
            if copiedToast {
                Text("已复制到剪贴板")
                    .font(.caption.weight(.medium))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(.ultraThinMaterial, in: Capsule())
                    .padding(.top, 8)
                    .transition(.opacity)
            }
        }
        .sheet(isPresented: $showShareSheet) {
            if let url = exportItemURL {
                ShareSheet(items: [url])
            }
        }
        .onAppear {
            if let audioURL = transcriptStore.audioURL(for: record) {
                playback.load(url: audioURL)
            }
        }
        .onDisappear {
            playback.stop()
        }
    }

    private var headerMeta: some View {
        HStack(spacing: 10) {
            Label(ModelCatalog.languageLabel(for: record.languageCode), systemImage: "globe")
            Text("·")
            Label(TranscriptExporter.formatClock(record.duration), systemImage: "clock")
            Spacer()
            Text("\(record.words.count) 词")
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }

    private func segmentRow(_ segment: TranscriptSegment) -> some View {
        let isActive = playback.isPlaying && playback.currentTime >= segment.startTime && playback.currentTime <= segment.endTime + 0.15
        return Button {
            playback.seek(to: segment.startTime, autoPlay: true)
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                Text("\(TranscriptExporter.formatClock(segment.startTime))  →  \(TranscriptExporter.formatClock(segment.endTime))")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(isActive ? Color.accentColor : Color.secondary)
                Text(segment.text)
                    .font(.body)
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(14)
            .background(
                isActive ? Color.accentColor.opacity(0.12) : Color(.secondarySystemGroupedBackground),
                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(isActive ? Color.accentColor.opacity(0.45) : Color.clear, lineWidth: 1.5)
            )
        }
        .buttonStyle(.plain)
    }

    private var audioPlayerBar: some View {
        VStack(spacing: 8) {
            Slider(
                value: Binding(
                    get: { playback.currentTime },
                    set: { playback.seek(to: $0, autoPlay: playback.isPlaying) }
                ),
                in: 0...max(0.1, playback.duration)
            )

            HStack {
                Text(TranscriptExporter.formatClock(playback.currentTime))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 48, alignment: .leading)

                Spacer()

                Button {
                    playback.seek(to: max(0, playback.currentTime - 10), autoPlay: playback.isPlaying)
                } label: {
                    Image(systemName: "gobackward.10")
                        .font(.title3)
                }

                Button {
                    playback.togglePlayPause()
                } label: {
                    Image(systemName: playback.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                        .font(.system(size: 40))
                }
                .padding(.horizontal, 16)

                Button {
                    playback.seek(to: min(playback.duration, playback.currentTime + 10), autoPlay: playback.isPlaying)
                } label: {
                    Image(systemName: "goforward.10")
                        .font(.title3)
                }

                Spacer()

                Button {
                    if let idx = rates.firstIndex(of: playback.playbackRate) {
                        playback.playbackRate = rates[(idx + 1) % rates.count]
                    } else {
                        playback.playbackRate = 1.0
                    }
                } label: {
                    Text(String(format: "%.2gx", playback.playbackRate))
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(.quaternary, in: Capsule())
                }
                .frame(width: 52, alignment: .trailing)
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial)
    }
}

private struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
