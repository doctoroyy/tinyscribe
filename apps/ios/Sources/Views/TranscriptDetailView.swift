import SwiftUI
import UIKit

private enum DetailSectionTab: String, CaseIterable {
    case summary = "摘要与待办"
    case transcript = "逐字稿"
    case compare = "原文对比"

    var icon: String {
        switch self {
        case .summary: return "sparkles"
        case .transcript: return "text.bubble"
        case .compare: return "doc.on.doc"
        }
    }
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
    @State private var showExportSheet = false

    @State private var selectedSection: DetailSectionTab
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
    @State private var checkedTodoLines: Set<Int> = []
    @State private var renamingSpeakerID: String?
    @State private var renamingSpeakerName = ""

    // Cached, derived presentation data. Rebuilt only when record changes, never on playback ticks.
    @State private var audioAvailable = false
    @State private var speakerColorMap: [String: Color] = [:]
    @State private var fallbackParagraphs: [String] = []
    @State private var correctedParagraphs: [String] = []
    @State private var originalParagraphs: [String] = []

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
        self._selectedSection = State(initialValue: record.hasSummary ? .summary : .transcript)
        self._selectedMode = State(initialValue: record.correctionMode ?? modelManager.defaultCorrectionMode)
        self._selectedCustomPromptID = State(initialValue: modelManager.selectedCustomPromptID)
        self._audioAvailable = State(initialValue: transcriptStore.audioURL(for: record) != nil)
    }

    private var activeCustomPrompt: CustomPrompt? {
        guard entitlementManager.isPro, let id = selectedCustomPromptID else { return nil }
        return promptStore.prompt(id: id)
    }

    private var activeStyleLabel: String {
        activeCustomPrompt?.name ?? selectedMode.titleZH
    }

    private var hasAudio: Bool {
        audioAvailable
    }

    /// Recomputes cached derived data from the current record (speaker colors, paragraph splits, timeline).
    private func rebuildDerivedData() {
        var colors: [String: Color] = [:]
        var order = 0
        for segment in record.segments {
            guard let id = segment.speakerID, colors[id] == nil else { continue }
            colors[id] = TSTheme.speakerPalette[order % TSTheme.speakerPalette.count]
            order += 1
        }
        speakerColorMap = colors
        playback.setSegments(record.segments)
        fallbackParagraphs = TranscriptParagraphSplitter.split(record.correctedText ?? record.fullText)
        correctedParagraphs = TranscriptParagraphSplitter.split(record.correctedText ?? "")
        originalParagraphs = TranscriptParagraphSplitter.split(record.fullText)
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            TSTheme.canvas.ignoresSafeArea()

            if isEditing {
                editForm
            } else {
                VStack(spacing: 0) {
                    if hasAudio {
                        AudioPlayerHeaderView(
                            playback: playback,
                            seed: record.id.uuidString,
                            fallbackDuration: record.duration,
                            rates: rates
                        )
                            .padding(.horizontal, 16)
                            .padding(.top, 8)
                            .padding(.bottom, 10)
                    }

                    sectionSwitcher
                        .padding(.horizontal, 16)
                        .padding(.bottom, 10)

                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 14) {
                            headerMetaBar

                            switch selectedSection {
                            case .summary:
                                summaryTabContent
                            case .transcript:
                                transcriptTabContent
                            case .compare:
                                compareTabContent
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.top, 4)
                        .padding(.bottom, 96)
                    }
                }

                floatingBottomBar
            }
        }
        .preference(key: TSHideDockPreferenceKey.self, value: true)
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
                        .fontWeight(.semibold)
                }

                if !isEditing {
                    Button {
                        showToolsSheet = true
                    } label: {
                        Image(systemName: "slider.horizontal.3")
                    }
                    .accessibilityLabel("词库与提示词")
                }
            }
        }
        .overlay(alignment: .top) {
            if copiedToast {
                Label("已复制到剪贴板", systemImage: "checkmark.circle.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(TSTheme.inkPrimary.opacity(0.92), in: Capsule())
                    .padding(.top, 10)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .sheet(isPresented: $showExportSheet) {
            ExportFormatSheet(
                record: record,
                isPro: entitlementManager.isPro,
                onCopy: { text in
                    UIPasteboard.general.string = text
                    showExportSheet = false
                    flashCopied()
                },
                onExport: { fmt in
                    showExportSheet = false
                    if fmt.requiresPro && !entitlementManager.hasAccess(to: .proExports) {
                        paywallFeature = .proExports
                        showPaywall = true
                    } else {
                        export(format: fmt)
                    }
                }
            )
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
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
        .alert("重命名说话人", isPresented: Binding(get: { renamingSpeakerID != nil }, set: { if !$0 { renamingSpeakerID = nil } })) {
            TextField("说话人名称", text: $renamingSpeakerName)
            Button("取消", role: .cancel) { renamingSpeakerID = nil }
            Button("保存") {
                if let id = renamingSpeakerID, record.renameSpeaker(id: id, to: renamingSpeakerName) {
                    transcriptStore.save(record)
                }
                renamingSpeakerID = nil
            }
        } message: {
            Text("整篇转录中该说话人的所有分段都会同步更新。")
        }
        .alert("尚未下载本地大模型", isPresented: $showNeedModelAlert) {
            Button("去下载") { openModelsTab() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("请先在「设置」页下载一个端侧本地大模型（推荐 Qwen2.5 1.5B），即可离线执行 AI 纠错与摘要。")
        }
        .alert("AI 处理失败", isPresented: Binding(get: { correctionError != nil }, set: { if !$0 { correctionError = nil } })) {
            Button("确定", role: .cancel) {}
        } message: {
            Text(correctionError ?? "")
        }
        .onAppear {
            let url = transcriptStore.audioURL(for: record)
            audioAvailable = url != nil
            rebuildDerivedData()
            if let url {
                playback.load(url: url)
            }
        }
        .onChange(of: record) { _, _ in
            audioAvailable = transcriptStore.audioURL(for: record) != nil
            rebuildDerivedData()
        }
        .onDisappear {
            correctionTask?.cancel()
            summaryTask?.cancel()
            diarizationTask?.cancel()
            isDiarizing = false
            playback.stop()
        }
    }

    // MARK: - 3-Segment View Switcher

    private var sectionSwitcher: some View {
        HStack(spacing: 4) {
            ForEach(DetailSectionTab.allCases, id: \.self) { tab in
                let isSelected = selectedSection == tab
                Button {
                    TSHaptics.impact(.light)
                    withAnimation(.easeInOut(duration: 0.18)) {
                        selectedSection = tab
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: tab.icon)
                            .font(.caption2.weight(.semibold))
                        Text(tab.rawValue)
                            .font(.caption.weight(.semibold))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 9)
                    .foregroundStyle(isSelected ? .white : TSTheme.inkSecondary)
                    .background(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .fill(isSelected ? AnyShapeStyle(TSTheme.aiGradient) : AnyShapeStyle(Color.clear))
                    )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4)
        .background(TSTheme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(TSTheme.border, lineWidth: 0.8)
        )
    }

    // MARK: - Header Meta Bar

    private var headerMetaBar: some View {
        HStack(spacing: 10) {
            Label(TranscriptExporter.formatClock(record.duration), systemImage: "clock")
            Label(ModelCatalog.languageLabel(for: record.languageCode), systemImage: "globe")
            Label(record.sourceType == .microphone ? "实时录制" : "文件导入", systemImage: record.sourceType == .microphone ? "mic" : "doc")
            Spacer()
            Text(record.createdAt, format: .dateTime.month(.abbreviated).day().hour().minute())
                .monospacedDigit()
        }
        .font(.caption)
        .foregroundStyle(TSTheme.inkSecondary)
        .padding(.horizontal, 4)
    }

    // MARK: - Tab 1: Summary & Action Items

    private var summaryTabContent: some View {
        VStack(alignment: .leading, spacing: 14) {
            // AI Summary Card
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Label("本地 AI 摘要与待办", systemImage: "sparkles")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(TSTheme.aiIndigo)
                    Spacer()

                    if correctionService.isSummarizing {
                        Button("取消", role: .destructive) {
                            summaryTask?.cancel()
                        }
                        .font(.caption.weight(.semibold))
                    } else {
                        if let summary = record.summaryText, !summary.isEmpty {
                            Button {
                                UIPasteboard.general.string = summary
                                flashCopied()
                            } label: {
                                Image(systemName: "doc.on.doc")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(TSTheme.inkSecondary)
                                    .padding(7)
                                    .background(TSTheme.surfaceSecondary, in: Circle())
                            }
                            .buttonStyle(.plain)
                        }

                        Button {
                            TSHaptics.impact(.light)
                            startSummary()
                        } label: {
                            Label(record.hasSummary ? "重新生成" : "生成摘要", systemImage: "text.badge.checkmark")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(TSTheme.aiGradient, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .disabled(correctionService.isCorrecting || record.fullText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }

                if correctionService.isSummarizing {
                    AIStreamingProgressBox(
                        correctionService: correctionService,
                        showCancelButton: false,
                        onCancel: { summaryTask?.cancel() }
                    )
                } else if let summary = record.summaryText, !summary.isEmpty {
                    let lines = summary.components(separatedBy: .newlines).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(Array(lines.enumerated()), id: \.offset) { idx, line in
                            let trimmed = line.trimmingCharacters(in: .whitespaces)
                            let isBullet = trimmed.hasPrefix("- ") || trimmed.hasPrefix("• ") || trimmed.hasPrefix("* ") || trimmed.hasPrefix("[ ]") || trimmed.hasPrefix("- [ ]")
                            if isBullet {
                                let cleanLine = trimmed
                                    .replacingOccurrences(of: "- [ ] ", with: "")
                                    .replacingOccurrences(of: "[ ] ", with: "")
                                    .replacingOccurrences(of: "- ", with: "")
                                    .replacingOccurrences(of: "• ", with: "")
                                    .replacingOccurrences(of: "* ", with: "")
                                let isDone = checkedTodoLines.contains(idx)
                                Button {
                                    TSHaptics.impact(.light)
                                    if isDone { checkedTodoLines.remove(idx) } else { checkedTodoLines.insert(idx) }
                                } label: {
                                    HStack(alignment: .top, spacing: 9) {
                                        Image(systemName: isDone ? "checkmark.circle.fill" : "circle")
                                            .font(.subheadline)
                                            .foregroundStyle(isDone ? TSTheme.privacyGreen : TSTheme.aiIndigo)
                                            .padding(.top, 2)
                                        Text(cleanLine)
                                            .font(.subheadline)
                                            .strikethrough(isDone)
                                            .foregroundStyle(isDone ? TSTheme.inkTertiary : TSTheme.inkPrimary)
                                            .multilineTextAlignment(.leading)
                                    }
                                }
                                .buttonStyle(.plain)
                            } else {
                                Text(line)
                                    .font(.subheadline)
                                    .foregroundStyle(TSTheme.inkPrimary)
                                    .lineSpacing(4)
                                    .textSelection(.enabled)
                            }
                        }
                    }

                    if let modelName = record.summaryModelName {
                        HStack(spacing: 6) {
                            Image(systemName: "cpu")
                            Text("由 \(modelName) 本地生成")
                            if let sec = record.summaryLatencySeconds {
                                Text("· \(String(format: "%.1fs", sec))")
                            }
                        }
                        .font(.caption2)
                        .foregroundStyle(TSTheme.inkTertiary)
                        .padding(.top, 4)
                    }
                } else {
                    Text("点击「生成摘要」，使用端侧本地大模型自动提炼会议要点与可执行待办，不上传任何文字。")
                        .font(.subheadline)
                        .foregroundStyle(TSTheme.inkSecondary)
                        .lineSpacing(4)
                }
            }
            .tsCardStyle(cornerRadius: TSTheme.radiusMedium, padding: 16, accentBorder: TSTheme.aiIndigo.opacity(0.32))

            // Quick AI Correction Style Pills Card
            aiStyleCard

            // Organization & Speaker Diarization
            TranscriptOrganizationCard(record: $record, transcriptStore: transcriptStore)

            SpeakerDiarizationCard(
                record: record,
                audioAvailable: hasAudio,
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
        }
    }

    private var aiStyleCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("一键 AI 整理风格", systemImage: "wand.and.stars")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(TSTheme.inkPrimary)
                Spacer()
                if !entitlementManager.isPro {
                    Text("今日免费 \(entitlementManager.remainingFreeCorrectionsToday)/\(entitlementManager.quotaTracker.dailyLimit)")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(TSTheme.inkSecondary)
                }
            }

            if correctionService.isCorrecting {
                AIStreamingProgressBox(
                    correctionService: correctionService,
                    showCancelButton: true,
                    onCancel: { correctionTask?.cancel() }
                )
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(CorrectionMode.allCases) { mode in
                            let selected = (selectedCustomPromptID == nil && selectedMode == mode)
                            Button {
                                TSHaptics.impact(.light)
                                selectedMode = mode
                                selectedCustomPromptID = nil
                            } label: {
                                Label(mode.titleZH, systemImage: mode.systemImage)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(selected ? .white : TSTheme.inkPrimary)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 8)
                                    .background(
                                        Capsule().fill(selected ? AnyShapeStyle(TSTheme.aiGradient) : AnyShapeStyle(TSTheme.surfaceSecondary))
                                    )
                            }
                            .buttonStyle(.plain)
                        }

                        ForEach(promptStore.prompts) { item in
                            let selected = (selectedCustomPromptID == item.id && entitlementManager.isPro)
                            Button {
                                TSHaptics.impact(.light)
                                if entitlementManager.isPro {
                                    selectedCustomPromptID = item.id
                                } else {
                                    paywallFeature = .customPrompts
                                    showPaywall = true
                                }
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: entitlementManager.isPro ? item.systemImage : "lock.fill")
                                    Text(item.name)
                                }
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(selected ? .white : TSTheme.aiIndigo)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .background(
                                    Capsule().fill(selected ? AnyShapeStyle(TSTheme.aiGradient) : AnyShapeStyle(TSTheme.aiIndigo.opacity(0.11)))
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                HStack {
                    if let modelName = record.correctionModelName, let styleLabel = record.correctionStyleLabel {
                        Text("上次：\(modelName) · \(styleLabel)")
                            .font(.caption2)
                            .foregroundStyle(TSTheme.inkTertiary)
                    } else {
                        Text("当前风格：\(activeStyleLabel)")
                            .font(.caption2)
                            .foregroundStyle(TSTheme.inkTertiary)
                    }
                    Spacer()
                    Button {
                        TSHaptics.impact(.light)
                        startCorrection()
                    } label: {
                        Label(record.hasCorrection ? "重新整理" : "开始 AI 修正", systemImage: "sparkles")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(TSTheme.aiGradient, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(correctionService.isSummarizing || record.fullText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .tsCardStyle(cornerRadius: TSTheme.radiusMedium, padding: 14)
    }

    // MARK: - Tab 2: Dialogue Transcript

    @ViewBuilder
    private var transcriptTabContent: some View {
        if !record.segments.isEmpty {
            // Lazy: only rows near the viewport are instantiated, even for thousands of segments.
            // Reads playback.activeSegmentID (changes only at segment boundaries), never currentTime.
            let activeID = playback.activeSegmentID
            LazyVStack(spacing: 10) {
                ForEach(record.segments) { segment in
                    TranscriptSegmentRow(
                        segment: segment,
                        isActive: segment.id == activeID,
                        speakerColor: segment.speakerID.flatMap { speakerColorMap[$0] } ?? TSTheme.inkTertiary,
                        hasAudio: audioAvailable,
                        onSeek: { start in
                            playback.seek(to: start, autoPlay: true)
                        },
                        onRenameSpeaker: { id, name in
                            renamingSpeakerID = id
                            renamingSpeakerName = name
                        }
                    )
                    .equatable()
                }
            }
        } else {
            LazyVStack(alignment: .leading, spacing: 8) {
                if fallbackParagraphs.isEmpty {
                    Text("（无文本内容）")
                        .font(.body)
                        .foregroundStyle(TSTheme.inkPrimary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    ForEach(fallbackParagraphs.indices, id: \.self) { index in
                        Text(fallbackParagraphs[index])
                            .font(.body)
                            .foregroundStyle(TSTheme.inkPrimary)
                            .lineSpacing(6)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .tsCardStyle(cornerRadius: TSTheme.radiusMedium, padding: 16)
        }
    }

    // MARK: - Tab 3: Original vs AI Corrected Comparison

    private var compareTabContent: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let corrected = record.correctedText, !corrected.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        TSBadge(text: "AI 修正版", systemImage: "sparkles", tint: TSTheme.aiIndigo)
                        if let style = record.correctionStyleLabel {
                            Text(style)
                                .font(.caption)
                                .foregroundStyle(TSTheme.inkSecondary)
                        }
                        Spacer()
                        Button {
                            UIPasteboard.general.string = corrected
                            flashCopied()
                        } label: {
                            Label("复制", systemImage: "doc.on.doc")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(TSTheme.aiIndigo)
                        }
                        .buttonStyle(.plain)
                    }

                    if let notices = record.correctionGuardNotices, !notices.isEmpty {
                        DisclosureGroup {
                            VStack(alignment: .leading, spacing: 4) {
                                ForEach(notices.indices, id: \.self) { index in
                                    Text("• \(notices[index])")
                                        .font(.caption)
                                        .foregroundStyle(TSTheme.inkSecondary)
                                }
                            }
                            .padding(.top, 4)
                        } label: {
                            Label("防改写护栏已保护 \(notices.count) 处数字或关键实体", systemImage: "checkmark.shield.fill")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(TSTheme.privacyGreen)
                        }
                        .padding(10)
                        .background(TSTheme.privacyGreen.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
                    }

                    LazyVStack(alignment: .leading, spacing: 8) {
                        ForEach(correctedParagraphs.indices, id: \.self) { index in
                            Text(correctedParagraphs[index])
                                .font(.body)
                                .foregroundStyle(TSTheme.inkPrimary)
                                .lineSpacing(6)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                .tsCardStyle(cornerRadius: TSTheme.radiusMedium, padding: 16, accentBorder: TSTheme.aiIndigo.opacity(0.28))
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        TSBadge(text: "尚未 AI 修正", systemImage: "sparkles", tint: TSTheme.inkSecondary)
                        Spacer()
                        Button("立即修正") {
                            selectedSection = .summary
                            startCorrection()
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(TSTheme.aiIndigo)
                    }
                    Text("运行端侧 AI 修正后，可在此对比修正稿与原始逐字稿。")
                        .font(.caption)
                        .foregroundStyle(TSTheme.inkSecondary)
                }
                .tsCardStyle(cornerRadius: TSTheme.radiusMedium, padding: 14)
            }

            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    TSBadge(text: "原始语音转写", systemImage: "waveform", tint: TSTheme.inkSecondary)
                    Spacer()
                    Button {
                        UIPasteboard.general.string = record.fullText
                        flashCopied()
                    } label: {
                        Label("复制", systemImage: "doc.on.doc")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(TSTheme.inkSecondary)
                    }
                    .buttonStyle(.plain)
                }

                LazyVStack(alignment: .leading, spacing: 8) {
                    if originalParagraphs.isEmpty {
                        Text("（无文本内容）")
                            .font(.body)
                            .foregroundStyle(TSTheme.inkSecondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        ForEach(originalParagraphs.indices, id: \.self) { index in
                            Text(originalParagraphs[index])
                                .font(.body)
                                .foregroundStyle(TSTheme.inkSecondary)
                                .lineSpacing(6)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
            }
            .tsCardStyle(cornerRadius: TSTheme.radiusMedium, padding: 16)
        }
    }

    // MARK: - Floating Bottom Quick Action Bar

    private var floatingBottomBar: some View {
        HStack(spacing: 6) {
            bottomActionButton(title: "复制", icon: "doc.on.doc") {
                TSHaptics.impact(.light)
                let textToCopy: String = {
                    switch selectedSection {
                    case .summary:
                        return record.summaryText ?? record.correctedText ?? record.fullText
                    case .transcript:
                        return record.speakers.isEmpty ? (record.correctedText ?? record.fullText) : record.speakerTranscript
                    case .compare:
                        return record.correctedText ?? record.fullText
                    }
                }()
                UIPasteboard.general.string = textToCopy
                flashCopied()
            }

            bottomActionButton(title: isDiarizing ? "区分中" : "说话人", icon: "person.2.wave.2") {
                TSHaptics.impact(.light)
                if isDiarizing {
                    diarizationTask?.cancel()
                    isDiarizing = false
                } else {
                    startDiarization()
                }
            }
            .disabled(!hasAudio || record.segments.isEmpty)
            .opacity((!hasAudio || record.segments.isEmpty) ? 0.45 : 1)

            Menu {
                ForEach(CorrectionMode.allCases) { mode in
                    Button {
                        selectedMode = mode
                        selectedCustomPromptID = nil
                        startCorrection()
                    } label: {
                        Label(mode.titleZH, systemImage: mode.systemImage)
                    }
                }
                if !promptStore.prompts.isEmpty {
                    Divider()
                    ForEach(promptStore.prompts) { item in
                        Button {
                            if entitlementManager.isPro {
                                selectedCustomPromptID = item.id
                                startCorrection()
                            } else {
                                paywallFeature = .customPrompts
                                showPaywall = true
                            }
                        } label: {
                            Label(item.name, systemImage: item.systemImage)
                        }
                    }
                }
            } label: {
                VStack(spacing: 3) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 15, weight: .semibold))
                    Text("AI 风格")
                        .font(.system(size: 10, weight: .semibold))
                }
                .foregroundStyle(TSTheme.aiIndigo)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            }

            bottomActionButton(title: "导出", icon: "square.and.arrow.up", highlight: true) {
                TSHaptics.impact(.light)
                showExportSheet = true
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(
            Capsule(style: .continuous)
                .fill(.ultraThinMaterial)
                .overlay(Capsule(style: .continuous).strokeBorder(TSTheme.border, lineWidth: 0.9))
                .shadow(color: Color.black.opacity(0.14), radius: 14, x: 0, y: 6)
        )
        .padding(.horizontal, 20)
        .padding(.bottom, 10)
    }

    private func bottomActionButton(title: String, icon: String, highlight: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .semibold))
                Text(title)
                    .font(.system(size: 10, weight: .semibold))
            }
            .foregroundStyle(highlight ? .white : TSTheme.inkPrimary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .background(
                Group {
                    if highlight {
                        Capsule().fill(TSTheme.aiGradient)
                    }
                }
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Edit Form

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

    // MARK: - Actions (Preserved)

    private func export(format: ExportFormat) {
        let preferCorrected = record.hasCorrection
        if let url = try? TranscriptExporter.writeTemporaryFile(for: record, format: format, preferCorrected: preferCorrected) {
            exportItemURL = url
            showShareSheet = true
        }
    }

    private func flashCopied() {
        withAnimation { copiedToast = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
            withAnimation { copiedToast = false }
        }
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
                selectedSection = .compare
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
                for item in result {
                    if let index = record.segments.firstIndex(where: { $0.id == item.id }) {
                        record.segments[index].speakerID = item.speakerID
                        record.segments[index].speakerLabel = item.speakerLabel
                    }
                }
                transcriptStore.save(record)
                isDiarizing = false
                selectedSection = .transcript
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
                selectedSection = .summary
            } catch is CancellationError {
                return
            } catch {
                correctionError = error.localizedDescription
            }
        }
    }
}

// MARK: - Interactive Visual Audio Waveform Scrubber

private struct AudioWaveformScrubber: View {
    let bars: [CGFloat]
    let progress: Double
    let onSeek: (Double) -> Void

    var body: some View {
        GeometryReader { geo in
            Canvas { context, size in
                let samples = bars
                let count = samples.count
                let gap: CGFloat = 2.5
                let barWidth = max(2.2, (size.width - gap * CGFloat(count - 1)) / CGFloat(count))
                let midY = size.height / 2

                for (idx, amp) in samples.enumerated() {
                    let frac = Double(idx) / Double(max(1, count - 1))
                    let barHeight = max(5, amp * size.height)
                    let x = CGFloat(idx) * (barWidth + gap)
                    let rect = CGRect(x: x, y: midY - barHeight / 2, width: barWidth, height: barHeight)
                    let path = Path(roundedRect: rect, cornerRadius: barWidth / 2)
                    let color = frac <= progress ? TSTheme.aiIndigo : TSTheme.inkTertiary.opacity(0.32)
                    context.fill(path, with: .color(color))
                }
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        let frac = min(1, max(0, value.location.x / max(1, geo.size.width)))
                        onSeek(frac)
                    }
            )
        }
    }
}

// MARK: - Rich Export Sheet

private struct ExportFormatSheet: View {
    let record: TranscriptRecord
    let isPro: Bool
    let onCopy: (String) -> Void
    let onExport: (ExportFormat) -> Void
    @Environment(\.dismiss) private var dismiss

    private func meta(for fmt: ExportFormat) -> (icon: String, desc: String) {
        switch fmt {
        case .txt: return ("doc.plaintext", "纯文本格式，通用轻量")
        case .markdown: return ("doc.richtext", "带标题与结构，适合 Notion / Obsidian")
        case .srt: return ("captions.bubble", "标准时间轴字幕，适合剪辑软件")
        case .json: return ("curlybraces", "含词级时间戳与说话人结构化数据")
        case .pdf: return ("doc.fill", "精美中文排版，含摘要、待办与时间戳")
        case .docx: return ("doc.text.fill", "标准 Word 文档，便于办公审阅与分享")
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("快捷复制")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(TSTheme.inkSecondary)

                    HStack(spacing: 10) {
                        if let corrected = record.correctedText, !corrected.isEmpty {
                            quickCopyPill("复制 AI 修正版", icon: "sparkles") { onCopy(corrected) }
                        }
                        if let summary = record.summaryText, !summary.isEmpty {
                            quickCopyPill("复制摘要待办", icon: "list.bullet.rectangle") { onCopy(summary) }
                        }
                        quickCopyPill("复制原文", icon: "doc.on.doc") { onCopy(record.fullText) }
                    }

                    Text("导出文件")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(TSTheme.inkSecondary)
                        .padding(.top, 4)

                    VStack(spacing: 10) {
                        ForEach(ExportFormat.allCases) { fmt in
                            let info = meta(for: fmt)
                            let locked = fmt.requiresPro && !isPro
                            Button {
                                onExport(fmt)
                            } label: {
                                HStack(spacing: 12) {
                                    ZStack {
                                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                                            .fill(TSTheme.aiIndigo.opacity(0.12))
                                            .frame(width: 38, height: 38)
                                        Image(systemName: info.icon)
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(TSTheme.aiIndigo)
                                    }

                                    VStack(alignment: .leading, spacing: 2) {
                                        HStack(spacing: 6) {
                                            Text(fmt.rawValue.uppercased())
                                                .font(.subheadline.weight(.semibold))
                                                .foregroundStyle(TSTheme.inkPrimary)
                                            if locked {
                                                TSBadge(text: "Pro", systemImage: "lock.fill", tint: TSTheme.aiIndigo)
                                            }
                                        }
                                        Text(info.desc)
                                            .font(.caption)
                                            .foregroundStyle(TSTheme.inkSecondary)
                                    }

                                    Spacer()

                                    Image(systemName: "square.and.arrow.up")
                                        .font(.subheadline)
                                        .foregroundStyle(TSTheme.inkTertiary)
                                }
                                .tsCardStyle(cornerRadius: 14, padding: 12)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(16)
            }
            .background(TSTheme.canvas)
            .navigationTitle("导出与分享")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }

    private func quickCopyPill(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.caption.weight(.semibold))
                .foregroundStyle(TSTheme.inkPrimary)
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(TSTheme.surface, in: Capsule())
                .overlay(Capsule().strokeBorder(TSTheme.border, lineWidth: 0.8))
        }
        .buttonStyle(.plain)
    }
}

private struct ActivityShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

// MARK: - Sticky Visual Waveform Player
//
// Extracted into its own view so that only this header observes the high-frequency
// playback currentTime. The detail page and transcript rows never read currentTime.

private struct AudioPlayerHeaderView: View {
    let playback: AudioPlaybackService
    let seed: String
    let fallbackDuration: Double
    let rates: [Float]

    private static func makeBars(seed: String) -> [CGFloat] {
        var hash: UInt64 = 1469598103934665603
        for byte in seed.utf8 {
            hash ^= UInt64(byte)
            hash &*= 1099511628211
        }
        return (0..<56).map { idx in
            hash ^= UInt64(idx + 17) &* 0x9E3779B97F4A7C15
            hash = (hash << 13) ^ (hash >> 7)
            let normalized = Double(hash % 1000) / 1000.0
            return CGFloat(0.22 + normalized * 0.78)
        }
    }

    var body: some View {
        let effectiveDuration = max(1, playback.duration > 0 ? playback.duration : fallbackDuration)
        let progress = min(1, max(0, playback.currentTime / effectiveDuration))

        return VStack(spacing: 10) {
        AudioWaveformScrubber(
            bars: Self.makeBars(seed: seed),
            progress: progress,
            onSeek: { fraction in
                playback.seek(to: fraction * effectiveDuration, autoPlay: playback.isPlaying)
            }
        )
        .frame(height: 36)

        HStack(spacing: 14) {
            Text(TranscriptExporter.formatClock(playback.currentTime))
                .font(.caption2.weight(.semibold).monospacedDigit())
                .foregroundStyle(TSTheme.inkSecondary)
                .frame(width: 44, alignment: .leading)

            Spacer()

            Button {
                TSHaptics.impact(.light)
                playback.seek(to: max(0, playback.currentTime - 15), autoPlay: playback.isPlaying)
            } label: {
                Image(systemName: "gobackward.15")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(TSTheme.inkPrimary)
            }
            .buttonStyle(.plain)

            Button {
                TSHaptics.impact(.light)
                playback.togglePlayPause()
            } label: {
                ZStack {
                    Circle()
                        .fill(TSTheme.aiGradient)
                        .frame(width: 40, height: 40)
                        .shadow(color: TSTheme.aiIndigo.opacity(0.30), radius: 8, x: 0, y: 3)
                    Image(systemName: playback.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(.white)
                        .offset(x: playback.isPlaying ? 0 : 1)
                }
            }
            .buttonStyle(.plain)

            Button {
                TSHaptics.impact(.light)
                playback.seek(to: min(effectiveDuration, playback.currentTime + 15), autoPlay: playback.isPlaying)
            } label: {
                Image(systemName: "goforward.15")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(TSTheme.inkPrimary)
            }
            .buttonStyle(.plain)

            Spacer()

            Menu {
                ForEach(rates, id: \.self) { rate in
                    Button("\(String(format: "%.2gx", rate))") {
                        playback.playbackRate = rate
                    }
                }
            } label: {
                Text("\(String(format: "%.2gx", playback.playbackRate))")
                    .font(.caption2.weight(.bold).monospacedDigit())
                    .foregroundStyle(TSTheme.aiIndigo)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(TSTheme.aiIndigo.opacity(0.12), in: Capsule())
            }
        }
    }
    .tsCardStyle(cornerRadius: TSTheme.radiusMedium, padding: 14)
}
}


// MARK: - Isolated Streaming Progress Box

/// Leaf view that isolates `correctionService.progress`, `statusMessage`, and `streamingPreview`
/// observation so `TranscriptDetailView` and its `ScrollView` never re-render or shift height while scrolling.
private struct AIStreamingProgressBox: View {
    let correctionService: TranscriptCorrectionService
    let showCancelButton: Bool
    let onCancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ProgressView(value: correctionService.progress)
                .tint(TSTheme.aiIndigo)

            HStack {
                Text(correctionService.statusMessage)
                    .font(.caption)
                    .foregroundStyle(TSTheme.inkSecondary)
                    .lineLimit(1)
                Spacer()
                if showCancelButton {
                    Button("取消", role: .destructive, action: onCancel)
                        .font(.caption.weight(.semibold))
                }
            }

            if !correctionService.streamingPreview.isEmpty {
                Text(correctionService.streamingPreview)
                    .font(.footnote)
                    .foregroundStyle(TSTheme.inkPrimary)
                    .lineLimit(4)
                    .truncationMode(.head)
                    .padding(10)
                    .frame(maxWidth: .infinity, minHeight: 74, maxHeight: 74, alignment: .topLeading)
                    .clipped()
                    .background(TSTheme.surfaceSecondary, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
        }
    }
}
