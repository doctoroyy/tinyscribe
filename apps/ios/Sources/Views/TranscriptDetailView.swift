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
    let vocabularyStore: CustomVocabularyStore
    let promptStore: CustomPromptStore
    @Bindable var entitlementManager: EntitlementManager
    let openModelsTab: () -> Void

    @State private var record: TranscriptRecord
    @State private var playback = AudioPlaybackService()
    @State private var isEditing = false
    @State private var copiedToast = false
    @State private var exportItemURL: URL?
    @State private var showShareSheet = false

    @State private var selectedTab: TranscriptViewTab
    @State private var selectedMode: CorrectionMode
    @State private var selectedCustomPromptID: UUID?
    @State private var correctionTask: Task<Void, Never>?
    @State private var summaryTask: Task<Void, Never>?
    @State private var correctionError: String?
    @State private var showNeedModelAlert = false
    @State private var showToolsSheet = false
    @State private var showPaywall = false
    @State private var paywallFeature: ProFeature?
    @State private var diarizationTask: Task<Void, Never>?
    @State private var isDiarizing = false

    private let rates: [Float] = [0.75, 1.0, 1.25, 1.5, 2.0]

    init(
        record: TranscriptRecord,
        transcriptStore: TranscriptStore,
        modelManager: ModelManager,
        correctionService: TranscriptCorrectionService,
        vocabularyStore: CustomVocabularyStore,
        promptStore: CustomPromptStore,
        entitlementManager: EntitlementManager,
        openModelsTab: @escaping () -> Void
    ) {
        self.transcriptStore = transcriptStore
        self.modelManager = modelManager
        self.correctionService = correctionService
        self.vocabularyStore = vocabularyStore
        self.promptStore = promptStore
        self.entitlementManager = entitlementManager
        self.openModelsTab = openModelsTab
        self._record = State(initialValue: record)
        self._selectedTab = State(initialValue: record.hasCorrection ? .corrected : .raw)
        self._selectedMode = State(initialValue: record.correctionMode ?? modelManager.defaultCorrectionMode)
        self._selectedCustomPromptID = State(initialValue: modelManager.selectedCustomPromptID)
    }

    private var activeCustomPrompt: CustomPrompt? {
        guard entitlementManager.isPro, let id = selectedCustomPromptID else { return nil }
        return promptStore.prompt(id: id)
    }

    private var activeStyleLabel: String {
        activeCustomPrompt?.name ?? selectedMode.titleZH
    }

    private var activeStyleIcon: String {
        activeCustomPrompt?.systemImage ?? selectedMode.systemImage
    }

    var body: some View {
        VStack(spacing: 0) {
            if isEditing {
                editForm
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        headerMeta
                        TranscriptOrganizationCard(record: $record, transcriptStore: transcriptStore)
                        SpeakerDiarizationCard(
                            record: record,
                            audioAvailable: transcriptStore.audioURL(for: record) != nil,
                            isRunning: isDiarizing,
                            disabled: correctionService.isCorrecting || correctionService.isSummarizing,
                            run: startDiarization,
                            cancel: {
                                diarizationTask?.cancel()
                                isDiarizing = false
                            },
                            clear: {
                                record.clearSpeakers()
                                transcriptStore.save(record)
                            },
                            rename: { id, name in
                                if record.renameSpeaker(id: id, to: name) {
                                    transcriptStore.save(record)
                                }
                            }
                        )
                        aiCorrectionCard
                        summaryCard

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
                    exportMenu
                }
            }
        }
        .overlay(alignment: .top) {
            if copiedToast {
                Text("已复制到剪贴板")
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(.ultraThinMaterial, in: Capsule())
                    .padding(.top, 10)
                    .transition(.opacity)
            }
        }
        .sheet(isPresented: $showShareSheet) {
            if let url = exportItemURL {
                ActivityShareSheet(items: [url])
            }
        }
        .sheet(isPresented: $showToolsSheet) {
            NavigationStack {
                VocabularyAndPromptsView(
                    vocabularyStore: vocabularyStore,
                    promptStore: promptStore,
                    entitlementManager: entitlementManager,
                    initialTab: .prompts,
                    isPresentedInSheet: true
                )
            }
        }
        .sheet(isPresented: $showPaywall) {
            PaywallView(
                entitlementManager: entitlementManager,
                highlightFeature: paywallFeature
            )
        }
        .alert("尚未下载本地大模型", isPresented: $showNeedModelAlert) {
            Button("去下载") { openModelsTab() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("请先在「模型与设置」页下载一个端侧本地大模型（推荐 Qwen2.5 1.5B），即可离线执行 AI 纠错与摘要。")
        }
        .alert("AI 处理失败", isPresented: Binding(get: { correctionError != nil }, set: { if !$0 { correctionError = nil } })) {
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
            summaryTask?.cancel()
            diarizationTask?.cancel()
            isDiarizing = false
            playback.stop()
        }
    }

    private var editForm: some View {
        Form {
            Section("标题") {
                TextField("转录标题", text: $record.title)
            }
            if record.hasSummary {
                Section("AI 摘要与待办") {
                    TextEditor(text: Binding(
                        get: { record.summaryText ?? "" },
                        set: { record.summaryText = $0 }
                    ))
                    .frame(minHeight: 140)
                }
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
    }

    private var exportMenu: some View {
        Menu {
            if let corrected = record.correctedText, !corrected.isEmpty {
                Button {
                    UIPasteboard.general.string = corrected
                    flashCopied()
                } label: {
                    Label("复制 AI 修正版", systemImage: "sparkles")
                }
            }

            if let summary = record.summaryText, !summary.isEmpty {
                Button {
                    UIPasteboard.general.string = summary
                    flashCopied()
                } label: {
                    Label("复制摘要与待办", systemImage: "list.bullet.rectangle.portrait")
                }
            }

            Button {
                UIPasteboard.general.string = record.fullText
                flashCopied()
            } label: {
                Label("复制原始转写", systemImage: "doc.on.doc")
            }

            Divider()

            ForEach(ExportFormat.allCases) { fmt in
                Button {
                    if fmt.requiresPro && !entitlementManager.hasAccess(to: .proExports) {
                        paywallFeature = .proExports
                        showPaywall = true
                    } else {
                        export(format: fmt)
                    }
                } label: {
                    exportFormatLabel(for: fmt)
                }
            }
        } label: {
            Image(systemName: "ellipsis.circle")
        }
    }

    private func exportFormatLabel(for fmt: ExportFormat) -> some View {
        let locked = fmt.requiresPro && !entitlementManager.isPro
        return Label(
            locked ? "导出 \(fmt.rawValue.uppercased()) (Pro)" : "导出 \(fmt.rawValue.uppercased())",
            systemImage: locked ? "lock.fill" : "square.and.arrow.up"
        )
    }

    private func export(format: ExportFormat) {
        let preferCorrected = (selectedTab == .corrected) && record.hasCorrection
        if let url = try? TranscriptExporter.writeTemporaryFile(for: record, format: format, preferCorrected: preferCorrected) {
            exportItemURL = url
            showShareSheet = true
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
                Button {
                    showToolsSheet = true
                } label: {
                    Label("词库/提示词", systemImage: "slider.horizontal.3")
                        .font(.caption)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.indigo)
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
                        Section("内置修正模式") {
                            ForEach(CorrectionMode.allCases) { mode in
                                Button {
                                    selectedMode = mode
                                    selectedCustomPromptID = nil
                                } label: {
                                    Label(mode.titleZH, systemImage: mode.systemImage)
                                }
                            }
                        }

                        if !promptStore.prompts.isEmpty {
                            Section(entitlementManager.isPro ? "自定义提示词" : "自定义提示词 (Pro)") {
                                ForEach(promptStore.prompts) { item in
                                    Button {
                                        if entitlementManager.isPro {
                                            selectedCustomPromptID = item.id
                                        } else {
                                            paywallFeature = .customPrompts
                                            showPaywall = true
                                        }
                                    } label: {
                                        Label(item.name, systemImage: item.systemImage)
                                    }
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: activeStyleIcon)
                            Text(activeStyleLabel)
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
                    .disabled(correctionService.isSummarizing || record.fullText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                HStack(spacing: 8) {
                    if let modelName = record.correctionModelName, let styleLabel = record.correctionStyleLabel {
                        Text("上次：\(modelName) · \(styleLabel)")
                        if let sec = record.correctionLatencySeconds {
                            Text("· \(String(format: "%.1fs", sec))")
                        }
                    } else if !entitlementManager.isPro {
                        Text("免费额度剩余：今日 \(entitlementManager.remainingFreeCorrectionsToday)/\(entitlementManager.quotaTracker.dailyLimit) 次")
                    }
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
    }

    private var summaryCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("本地 AI 摘要与待办", systemImage: "list.bullet.rectangle.portrait")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.teal)
                Spacer()
                if correctionService.isSummarizing {
                    Button("取消", role: .destructive) {
                        summaryTask?.cancel()
                    }
                    .font(.caption.weight(.medium))
                } else {
                    if let summary = record.summaryText, !summary.isEmpty {
                        Button {
                            UIPasteboard.general.string = summary
                            flashCopied()
                        } label: {
                            Image(systemName: "doc.on.doc")
                                .font(.caption)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    }

                    Button {
                        startSummary()
                    } label: {
                        Label(record.hasSummary ? "重新生成" : "生成摘要与待办", systemImage: "text.badge.checkmark")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.teal)
                    .controlSize(.small)
                    .disabled(correctionService.isCorrecting || record.fullText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }

            if correctionService.isSummarizing {
                ProgressView(value: correctionService.progress)
                Text(correctionService.statusMessage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if !correctionService.streamingPreview.isEmpty {
                    Text(correctionService.streamingPreview)
                        .font(.footnote)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10))
                }
            } else if let summary = record.summaryText, !summary.isEmpty {
                Text(summary)
                    .font(.footnote)
                    .lineSpacing(4)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                    .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10))
                if let modelName = record.summaryModelName {
                    HStack(spacing: 6) {
                        Text("由 \(modelName) 本地生成")
                        if let sec = record.summaryLatencySeconds {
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
            if let notices = record.correctionGuardNotices, !notices.isEmpty {
                DisclosureGroup {
                    ForEach(Array(notices.enumerated()), id: .offset) { item in
                        Text(item.element)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                } label: {
                    Label("已拦截 \(notices.count) 处可能改变原意的修正", systemImage: "checkmark.shield")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }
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
            Text(record.fullText.isEmpty ? "（无文本内容）" : record.fullText)
                .font(.body)
                .lineSpacing(5)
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
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Text("\(TranscriptExporter.formatClock(segment.startTime)) - \(TranscriptExporter.formatClock(segment.endTime))")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(isActive ? Color.accentColor : .secondary)
                    if let speaker = segment.speakerLabel, !speaker.isEmpty {
                        Text(speaker)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(SpeakerColors.color(for: segment.speakerID, in: record))
                    }
                }
                Text(segment.text)
                    .font(.body)
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: 12)
                    .fill(isActive ? Color.accentColor.opacity(0.12) : Color(.secondarySystemGroupedBackground))
            )
        }
        .buttonStyle(.plain)
    }

    private var audioPlayerBar: some View {
        VStack(spacing: 8) {
            Slider(
                value: Binding(
                    get: { playback.currentTime },
                    set: { playback.seek(to: $0, autoPlay: false) }
                ),
                in: 0...max(1, playback.duration)
            )
            HStack {
                Text(TranscriptExporter.formatClock(playback.currentTime))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    playback.togglePlayPause()
                } label: {
                    Image(systemName: playback.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                        .font(.title)
                }
                Spacer()
                Menu {
                    ForEach(rates, id: \.self) { rate in
                        Button("\(String(format: "%.2gx", rate))") {
                            playback.playbackRate = rate
                        }
                    }
                } label: {
                    Text("\(String(format: "%.2gx", playback.playbackRate))")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color(.tertiarySystemGroupedBackground), in: Capsule())
                }
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 10)
        .background(.bar)
    }

    private func startCorrection() {
        guard let llm = modelManager.activeLLMModel, let llmURL = modelManager.activeLLMModelURL else {
            showNeedModelAlert = true
            return
        }
        guard entitlementManager.hasAccess(to: .unlimitedCorrections) else {
            paywallFeature = .unlimitedCorrections
            showPaywall = true
            return
        }

        correctionTask?.cancel()
        let mode = selectedMode
        let custom = activeCustomPrompt
        let vocab = entitlementManager.isPro ? vocabularyStore : nil
        correctionTask = Task {
            do {
                let correctionInput = (custom != nil && !record.speakers.isEmpty) ? record.speakerTranscript : record.fullText
                let result = try await correctionService.correct(
                    text: correctionInput,
                    mode: mode,
                    model: llm,
                    modelURL: llmURL,
                    customPrompt: custom,
                    vocabulary: vocab
                )
                entitlementManager.consumeCorrectionQuotaIfNeeded()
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

    private func startDiarization() {
        guard let url = transcriptStore.audioURL(for: record), !record.segments.isEmpty else { return }
        diarizationTask?.cancel()
        isDiarizing = true
        let segments = record.segments
        diarizationTask = Task { @MainActor in
            do {
                let result = try await SpeakerDiarizer.diarize(url: url, segments: segments)
                try Task.checkCancellation()
                // Only copy speaker assignments so edits made meanwhile are preserved.
                for item in result {
                    if let index = record.segments.firstIndex(where: { $0.id == item.id }) {
                        record.segments[index].speakerID = item.speakerID
                        record.segments[index].speakerLabel = item.speakerLabel
                    }
                }
                transcriptStore.save(record)
                isDiarizing = false
                if record.hasCorrection {
                    selectedTab = .raw
                }
            } catch is CancellationError {
                return
            } catch {
                if !Task.isCancelled {
                    isDiarizing = false
                    correctionError = error.localizedDescription
                }
            }
        }
    }

    private func startSummary() {
        guard let llm = modelManager.activeLLMModel, let llmURL = modelManager.activeLLMModelURL else {
            showNeedModelAlert = true
            return
        }
        guard entitlementManager.hasAccess(to: .unlimitedCorrections) else {
            paywallFeature = .unlimitedCorrections
            showPaywall = true
            return
        }

        summaryTask?.cancel()
        let sourceText = record.summaryInput
        summaryTask = Task {
            do {
                let result = try await correctionService.summarize(
                    text: sourceText,
                    model: llm,
                    modelURL: llmURL
                )
                entitlementManager.consumeCorrectionQuotaIfNeeded()
                record.applySummary(result)
                transcriptStore.save(record)
            } catch is CancellationError {
                return
            } catch {
                correctionError = error.localizedDescription
            }
        }
    }
}

private struct ActivityShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
