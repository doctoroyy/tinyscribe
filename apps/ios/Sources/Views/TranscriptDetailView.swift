import SwiftUI
import UIKit

private enum TranscriptViewTab: String, CaseIterable {
    case corrected = "AI 修正版"
    case raw = "原始转写"
}

struct TranscriptDetailView: View {
    let transcriptStore: TranscriptStore
    @Bindable var modelManager: ModelManager
    let correctionService: TranscriptCorrectionService
    let openModelsTab: () -> Void

    @State private var record: TranscriptRecord
    @State private var playback = AudioPlaybackService()
    @State private var isEditing = false
    @State private var copiedToast = false
    @State private var exportItemURL: URL?
    @State private var showShareSheet = false

    @State private var selectedTab: TranscriptViewTab
    @State private var selectedMode: CorrectionMode
    @State private var correctionTask: Task<Void, Never>?
    @State private var correctionError: String?
    @State private var showNeedModelAlert = false

    private let rates: [Float] = [0.75, 1.0, 1.25, 1.5, 2.0]

    init(
        record: TranscriptRecord,
        transcriptStore: TranscriptStore,
        modelManager: ModelManager,
        correctionService: TranscriptCorrectionService,
        openModelsTab: @escaping () -> Void
    ) {
        self.transcriptStore = transcriptStore
        self.modelManager = modelManager
        self.correctionService = correctionService
        self.openModelsTab = openModelsTab
        self._record = State(initialValue: record)
        self._selectedTab = State(initialValue: record.hasCorrection ? .corrected : .raw)
        self._selectedMode = State(initialValue: record.correctionMode ?? modelManager.defaultCorrectionMode)
    }

    var body: some View {
        VStack(spacing: 0) {
            if isEditing {
                Form {
                    Section("标题") {
                        TextField("转录标题", text: $record.title)
                    }
                    if record.hasCorrection {
                        Section("AI 修正版正文") {
                            TextEditor(text: Binding(
                                get: { record.correctedText ?? "" },
                                set: { record.correctedText = $0 }
                            ))
                            .frame(minHeight: 200)
                        }
                    }
                    Section("原始转写正文") {
                        TextEditor(text: $record.fullText)
                            .frame(minHeight: 200)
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
                        aiCorrectionCard

                        if record.hasCorrection {
                            Picker("查看版本", selection: $selectedTab) {
                                ForEach(TranscriptViewTab.allCases, id: \.self) { tab in
                                    Text(tab.rawValue).tag(tab)
                                }
                            }
                            .pickerStyle(.segmented)
                        }

                        if selectedTab == .corrected, let corrected = record.correctedText, !corrected.isEmpty {
                            correctedContentCard(corrected)
                        } else {
                            rawContentSection
                        }
                    }
                    .padding()
                }
                .background(Color(.systemGroupedBackground))
            }

            if transcriptStore.audioURL(for: record) != nil {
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
                        if let corrected = record.correctedText, !corrected.isEmpty {
                            Button {
                                UIPasteboard.general.string = corrected
                                flashCopied()
                            } label: {
                                Label("复制 AI 修正版", systemImage: "sparkles")
                            }
                        }

                        Button {
                            UIPasteboard.general.string = record.fullText
                            flashCopied()
                        } label: {
                            Label("复制原始转写", systemImage: "doc.on.doc")
                        }

                        Divider()

                        ForEach(ExportFormat.allCases) { format in
                            Button {
                                let preferCorrected = (selectedTab == .corrected && record.hasCorrection)
                                if let url = try? TranscriptExporter.writeTemporaryFile(for: record, format: format, preferCorrected: preferCorrected) {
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
                    .font(.subheadline.weight(.medium))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(.ultraThinMaterial, in: Capsule())
                    .padding(.top, 8)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .sheet(isPresented: $showShareSheet) {
            if let url = exportItemURL {
                ActivityView(activityItems: [url])
            }
        }
        .alert("尚未下载本地大模型", isPresented: $showNeedModelAlert) {
            Button("前往下载模型") {
                openModelsTab()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("端侧 AI 转写修正需要先在「模型与设置」页下载一个本地 Qwen 模型（约 469 MB – 1.04 GB），之后完全离线可用。")
        }
        .alert("AI 修正失败", isPresented: Binding(get: { correctionError != nil }, set: { if !$0 { correctionError = nil } })) {
            Button("确定", role: .cancel) {}
        } message: {
            Text(correctionError ?? "")
        }
        .onAppear {
            if let url = transcriptStore.audioURL(for: record) {
                playback.load(url: url)
            }
        }
        .onDisappear {
            correctionTask?.cancel()
            playback.stop()
        }
    }

    private func flashCopied() {
        copiedToast = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
            copiedToast = false
        }
    }

    private var headerMeta: some View {
        HStack(spacing: 12) {
            Label(TranscriptExporter.formatClock(record.duration), systemImage: "clock")
            Label(ModelCatalog.languageLabel(for: record.languageCode), systemImage: "globe")
            Label(record.sourceType == .microphone ? "实时录制" : "文件导入", systemImage: record.sourceType == .microphone ? "mic" : "doc")
            Spacer()
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }

    private var aiCorrectionCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("端侧 AI 转写修正", systemImage: "sparkles")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.indigo)
                Spacer()
                if let active = modelManager.activeLLMModel {
                    Text(active.shortName)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Text("未安装模型")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }

            if correctionService.isCorrecting {
                VStack(alignment: .leading, spacing: 8) {
                    ProgressView(value: correctionService.progress)
                    HStack {
                        Text(correctionService.statusMessage)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("取消", role: .destructive) {
                            correctionTask?.cancel()
                        }
                        .font(.caption.weight(.medium))
                    }
                    if !correctionService.streamingPreview.isEmpty {
                        Text(correctionService.streamingPreview)
                            .font(.footnote)
                            .foregroundStyle(.primary)
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10))
                    }
                }
            } else {
                HStack(spacing: 10) {
                    Menu {
                        ForEach(CorrectionMode.allCases) { mode in
                            Button {
                                selectedMode = mode
                            } label: {
                                Label(mode.titleZH, systemImage: mode.systemImage)
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: selectedMode.systemImage)
                            Text(selectedMode.titleZH)
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.caption2)
                        }
                        .font(.subheadline)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10))
                    }

                    Spacer()

                    Button {
                        startCorrection()
                    } label: {
                        Label(record.hasCorrection ? "重新修正" : "一键 AI 修正", systemImage: "sparkles")
                            .font(.subheadline.weight(.semibold))
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.indigo)
                    .controlSize(.small)
                    .disabled(record.fullText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                if let modelName = record.correctionModelName, let mode = record.correctionMode {
                    HStack(spacing: 8) {
                        Text("上次修正：\(modelName) · \(mode.titleZH)")
                        if let sec = record.correctionLatencySeconds {
                            Text("· \(String(format: "%.1fs", sec))")
                        }
                    }
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                }
            }
        }
        .padding(14)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
    }

    private func correctedContentCard(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(text)
                .font(.body)
                .lineSpacing(5)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding()
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
    }

    @ViewBuilder
    private var rawContentSection: some View {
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

    private func segmentRow(_ segment: TranscriptSegment) -> some View {
        let isActive = playback.isPlaying && playback.currentTime >= segment.startTime && playback.currentTime <= segment.endTime + 0.3
        return Button {
            playback.seek(to: segment.startTime, autoPlay: true)
            if !playback.isPlaying {
                playback.togglePlayPause()
            }
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                Text("\(TranscriptExporter.formatClock(segment.startTime)) - \(TranscriptExporter.formatClock(segment.endTime))")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(isActive ? Color.accentColor : .secondary)
                Text(segment.text)
                    .font(.body)
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(14)
            .background(
                isActive ? Color.accentColor.opacity(0.12) : Color(.secondarySystemGroupedBackground),
                in: RoundedRectangle(cornerRadius: 14)
            )
        }
        .buttonStyle(.plain)
    }

    private var audioPlayerBar: some View {
        VStack(spacing: 8) {
            Divider()
            HStack(spacing: 14) {
                Button {
                    playback.togglePlayPause()
                } label: {
                    Image(systemName: playback.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                        .font(.system(size: 36))
                }

                VStack(spacing: 4) {
                    Slider(
                        value: Binding(
                            get: { playback.currentTime },
                            set: { playback.seek(to: $0, autoPlay: false) }
                        ),
                        in: 0...max(0.1, playback.duration)
                    )
                    HStack {
                        Text(TranscriptExporter.formatClock(playback.currentTime))
                        Spacer()
                        Text(TranscriptExporter.formatClock(playback.duration))
                    }
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                }

                Menu {
                    ForEach(rates, id: \.self) { r in
                        Button("\(String(format: "%.2g", r))x") {
                            playback.playbackRate = r
                        }
                    }
                } label: {
                    Text("\(String(format: "%.2g", playback.playbackRate))x")
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(Color(.tertiarySystemFill), in: Capsule())
                }
            }
            .padding(.horizontal)
            .padding(.bottom, 10)
        }
        .background(.bar)
    }

    private func startCorrection() {
        guard let llm = modelManager.activeLLMModel, let url = modelManager.activeLLMModelURL else {
            showNeedModelAlert = true
            return
        }
        let rawText = record.fullText
        let mode = selectedMode

        correctionTask?.cancel()
        correctionTask = Task {
            do {
                let result = try await correctionService.correct(
                    text: rawText,
                    mode: mode,
                    model: llm,
                    modelURL: url
                )
                record.applyCorrection(result)
                transcriptStore.save(record)
                selectedTab = .corrected
            } catch is CancellationError {
                return
            } catch {
                correctionError = error.localizedDescription
            }
        }
    }
}

private struct ActivityView: UIViewControllerRepresentable {
    let activityItems: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: activityItems, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
