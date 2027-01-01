import SwiftUI
import UIKit

struct TranscriptDetailView: View {
    let transcriptStore: TranscriptStore
    @Bindable var modelManager: ModelManager
    let correctionService: TranscriptCorrectionService
    let vocabularyStore: CustomVocabularyStore
    let promptStore: CustomPromptStore
    @Bindable var entitlementManager: EntitlementManager
    let openModelsTab: () -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var record: TranscriptRecord
    @State private var playback = AudioPlaybackService()
    @State private var isEditing = false
    @State private var copiedToast = false
    @State private var exportItemURL: URL?
    @State private var showShareSheet = false
    @State private var showExportSheet = false
    @State private var showAISheet = false
    @State private var showCompareSheet = false
    @State private var showOrganizationSheet = false
    @State private var showDeleteConfirm = false
    @State private var isSummaryExpanded = true
    @State private var showingCorrectedBody: Bool

    @State private var selectedMode: CorrectionMode
    @State private var selectedCustomPromptID: UUID?
    @State private var correctionTask: Task<Void, Never>?
    /// 本页已删除该记录后，不再允许任何保存把它写回。
    @State private var isDeleted = false
    @State private var summaryTask: Task<Void, Never>?
    @State private var correctionError: String?
    @State private var showNeedModelAlert = false
    @State private var showToolsSheet = false
    @State private var showPaywall = false
    @State private var paywallFeature: ProFeature?
    @State private var diarizationTask: Task<Void, Never>?
    @State private var isDiarizing = false
    @State private var renamingSpeakerID: String?
    @State private var renamingSpeakerName = ""

    // Cached, derived presentation data. Rebuilt only when record changes, never on playback ticks.
    @State private var audioAvailable = false
    @State private var speakerColorMap: [String: Color] = [:]
    @State private var fallbackParagraphs: [String] = []
    @State private var correctedParagraphs: [String] = []
    @State private var originalParagraphs: [String] = []

    private let rates: [Float] = [0.75, 1.0, 1.25, 1.5, 2.0]

    /// Muted, low-saturation 6pt speaker dot palette (04-visual-design-system §2.3).
    private static let mutedSpeakerDots: [Color] = [
        Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(red: 0.851, green: 0.635, blue: 0.580, alpha: 1) : UIColor(red: 0.788, green: 0.545, blue: 0.482, alpha: 1) }),
        Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(red: 0.616, green: 0.706, blue: 0.824, alpha: 1) : UIColor(red: 0.498, green: 0.608, blue: 0.749, alpha: 1) }),
        Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(red: 0.659, green: 0.749, blue: 0.647, alpha: 1) : UIColor(red: 0.561, green: 0.663, blue: 0.549, alpha: 1) }),
        Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(red: 0.804, green: 0.718, blue: 0.541, alpha: 1) : UIColor(red: 0.725, green: 0.627, blue: 0.431, alpha: 1) }),
        Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(red: 0.714, green: 0.659, blue: 0.784, alpha: 1) : UIColor(red: 0.627, green: 0.561, blue: 0.710, alpha: 1) }),
        Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(red: 0.608, green: 0.749, blue: 0.729, alpha: 1) : UIColor(red: 0.498, green: 0.659, blue: 0.639, alpha: 1) }),
    ]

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
        self._showingCorrectedBody = State(initialValue: record.hasCorrection && record.segments.isEmpty)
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

    private var copyableBodyText: String {
        if let corrected = record.correctedText, !corrected.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return corrected
        }
        if !record.speakers.isEmpty {
            return record.speakerTranscript
        }
        return record.fullText
    }

    private var headerMetadataLine: String {
        var parts: [String] = [
            record.createdAt.formatted(date: .abbreviated, time: .shortened),
            TranscriptExporter.formatClock(record.duration),
            ModelCatalog.languageLabel(for: record.languageCode),
        ]
        if let folderName = transcriptStore.folder(id: record.folderID)?.name, !folderName.isEmpty {
            parts.append(folderName)
        }
        if !record.tags.isEmpty {
            parts.append(record.tags.prefix(3).map { "#\($0)" }.joined(separator: " "))
        }
        return parts.joined(separator: " · ")
    }

    /// Recomputes cached derived data from the current record (speaker colors, paragraph splits, timeline).
    private func rebuildDerivedData() {
        var colors: [String: Color] = [:]
        var order = 0
        for segment in record.segments {
            guard let id = segment.speakerID, colors[id] == nil else { continue }
            colors[id] = Self.mutedSpeakerDots[order % Self.mutedSpeakerDots.count]
            order += 1
        }
        speakerColorMap = colors
        playback.setSegments(record.segments)
        fallbackParagraphs = TranscriptParagraphSplitter.split(record.correctedText ?? record.fullText)
        correctedParagraphs = TranscriptParagraphSplitter.split(record.correctedText ?? "")
        originalParagraphs = TranscriptParagraphSplitter.split(record.fullText)
    }

    /// Syncs background updates (e.g. post-recording auto AI correction) from TranscriptStore
    /// without clobbering in-progress manual edits.
    private func syncFromStoreIfNeeded(_ records: [TranscriptRecord]) {
        guard !isEditing else { return }
        guard let latest = records.first(where: { $0.id == record.id }) else { return }
        let hasMeaningfulUpdate = latest.updatedAt > record.updatedAt
            || latest.correctedText != record.correctedText
            || latest.summaryText != record.summaryText
        guard hasMeaningfulUpdate else { return }

        let gainedCorrection = !record.hasCorrection && latest.hasCorrection
        record = latest
        if gainedCorrection && !playback.isPlaying {
            showingCorrectedBody = true
        }
    }

    var body: some View {
        Group {
            if isEditing {
                editForm
            } else {
                readingBody
            }
        }
        .preference(key: TSHideDockPreferenceKey.self, value: true)
        .navigationTitle(isEditing ? "编辑记录" : "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    if isEditing {
                        record.updatedAt = Date()
                        if !isDeleted {
                            transcriptStore.saveIfPresent(record)
                        }
                    }
                    isEditing.toggle()
                } label: {
                    Text(isEditing ? "完成" : "编辑")
                        .fontWeight(.medium)
                }

                if !isEditing {
                    Menu {
                        Button {
                            showOrganizationSheet = true
                        } label: {
                            Label("归档与标签", systemImage: "folder")
                        }

                        Button {
                            showCompareSheet = true
                        } label: {
                            Label("查看原文对比", systemImage: "doc.on.doc")
                        }

                        Button {
                            transcriptStore.togglePin(record)
                            record.isPinned.toggle()
                            TSHaptics.impact(.light)
                        } label: {
                            Label(record.isPinned ? "取消置顶" : "置顶记录", systemImage: record.isPinned ? "pin.slash" : "pin")
                        }

                        Button {
                            showToolsSheet = true
                        } label: {
                            Label("自定义词库与提示词", systemImage: "slider.horizontal.3")
                        }

                        Divider()

                        Button(role: .destructive) {
                            showDeleteConfirm = true
                        } label: {
                            Label("删除记录", systemImage: "trash")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .accessibilityLabel("更多操作")
                }
            }

            if !isEditing {
                ToolbarItemGroup(placement: .bottomBar) {
                    Button {
                        TSHaptics.impact(.light)
                        UIPasteboard.general.string = copyableBodyText
                        flashCopied()
                    } label: {
                        Label("复制", systemImage: "doc.on.doc")
                    }
                    .accessibilityLabel("复制正文")

                    Spacer()

                    Button {
                        TSHaptics.impact(.light)
                        showAISheet = true
                    } label: {
                        Label("AI", systemImage: "sparkles")
                            .foregroundStyle(TSTheme.aiIndigo)
                    }
                    .accessibilityLabel("AI 整理与分析")

                    Spacer()

                    Button {
                        TSHaptics.impact(.light)
                        showExportSheet = true
                    } label: {
                        Label("分享", systemImage: "square.and.arrow.up")
                    }
                    .accessibilityLabel("导出与分享")
                }
            }
        }
        .overlay(alignment: .top) {
            if copiedToast {
                Text("已复制")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(TSTheme.surface)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(TSTheme.inkPrimary.opacity(0.90), in: Capsule())
                    .padding(.top, 10)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .sheet(isPresented: $showAISheet) {
            AIActionsSheet(
                record: record,
                hasAudio: hasAudio,
                isPro: entitlementManager.isPro,
                remainingFreeCorrections: entitlementManager.remainingFreeCorrectionsToday,
                dailyFreeLimit: entitlementManager.quotaTracker.dailyLimit,
                customPrompts: promptStore.prompts,
                selectedMode: $selectedMode,
                selectedCustomPromptID: $selectedCustomPromptID,
                isCorrecting: correctionService.isCorrecting,
                isSummarizing: correctionService.isSummarizing,
                isDiarizing: isDiarizing,
                onRunCorrection: {
                    showAISheet = false
                    startCorrection()
                },
                onRunSummary: {
                    showAISheet = false
                    startSummary()
                },
                onRunDiarization: {
                    showAISheet = false
                    startDiarization()
                },
                onClearSpeakers: {
                    record.clearSpeakers()
                    transcriptStore.saveIfPresent(record)
                },
                onRenameSpeaker: { id, currentName in
                    showAISheet = false
                    renamingSpeakerID = id
                    renamingSpeakerName = currentName
                },
                onRequestPro: { feature in
                    showAISheet = false
                    paywallFeature = feature
                    showPaywall = true
                }
            )
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showCompareSheet) {
            OriginalCompareSheet(
                record: record,
                correctedParagraphs: correctedParagraphs,
                originalParagraphs: originalParagraphs,
                onCopy: { text in
                    UIPasteboard.general.string = text
                    flashCopied()
                }
            )
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showOrganizationSheet) {
            DetailOrganizationSheet(record: $record, transcriptStore: transcriptStore)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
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
        .confirmationDialog("确定删除这条记录？", isPresented: $showDeleteConfirm, titleVisibility: .visible) {
            Button("删除记录", role: .destructive) {
                playback.stop()
                transcriptStore.delete(record)
                isDeleted = true
                dismiss()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("删除后将同时移除本地音频与转写文本，且无法恢复。")
        }
        .alert("重命名说话人", isPresented: Binding(get: { renamingSpeakerID != nil }, set: { if !$0 { renamingSpeakerID = nil } })) {
            TextField("说话人名称", text: $renamingSpeakerName)
            Button("取消", role: .cancel) { renamingSpeakerID = nil }
            Button("保存") {
                if let id = renamingSpeakerID, record.renameSpeaker(id: id, to: renamingSpeakerName) {
                    transcriptStore.saveIfPresent(record)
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
            Text("请先在「设置 → 离线模型与存储」下载端侧本地大模型（推荐 Qwen2.5 1.5B），即可离线执行 AI 纠错与摘要。")
        }
        .alert("AI 处理失败", isPresented: Binding(get: { correctionError != nil }, set: { if !$0 { correctionError = nil } })) {
            Button("确定", role: .cancel) {}
        } message: {
            Text(correctionError ?? "")
        }
        .onAppear {
            syncFromStoreIfNeeded(transcriptStore.records)
            let url = transcriptStore.audioURL(for: record)
            audioAvailable = url != nil
            rebuildDerivedData()
            if let url {
                playback.load(url: url)
            }
        }
        .onChange(of: transcriptStore.records) { _, newRecords in
            syncFromStoreIfNeeded(newRecords)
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

    // MARK: - Editorial Reading Layout

    private var readingBody: some View {
        VStack(spacing: 0) {
            if hasAudio {
                AudioPlayerHeaderView(
                    playback: playback,
                    audioURL: transcriptStore.audioURL(for: record),
                    fallbackDuration: record.duration,
                    rates: rates
                )
                Divider()
            }

            if correctionService.isCorrecting || correctionService.isSummarizing {
                AIStreamingProgressBox(
                    correctionService: correctionService,
                    showCancelButton: true,
                    onCancel: {
                        correctionTask?.cancel()
                        summaryTask?.cancel()
                    }
                )
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
                .background(TSTheme.canvas)
                Divider()
            } else if isDiarizing {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text("正在本机区分说话人…")
                        .font(.footnote)
                        .foregroundStyle(TSTheme.inkSecondary)
                    Spacer()
                    Button("取消", role: .destructive) {
                        diarizationTask?.cancel()
                        isDiarizing = false
                    }
                    .font(.footnote.weight(.medium))
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 10)
                .background(TSTheme.canvas)
                Divider()
            }

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    articleHeader
                        .padding(.top, 20)
                        .padding(.bottom, 16)

                    if record.hasSummary {
                        collapsibleSummaryBlock
                            .padding(.bottom, 20)
                    }

                    if record.hasCorrection {
                        correctionStatusStrip
                            .padding(.bottom, 14)
                    }

                    transcriptStream
                        .padding(.bottom, 40)
                }
                .padding(.horizontal, 20)
            }
        }
        .background(TSTheme.surface.ignoresSafeArea())
    }

    // MARK: - Article Header

    private var articleHeader: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(record.title)
                .font(.system(size: 26, weight: .bold))
                .foregroundStyle(TSTheme.inkPrimary)
                .lineSpacing(2)
                .textSelection(.enabled)

            Button {
                showOrganizationSheet = true
            } label: {
                Text(headerMetadataLine)
                    .font(.system(size: 13).monospacedDigit())
                    .foregroundStyle(TSTheme.inkTertiary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("归档与标签信息：\(headerMetadataLine)")

            let trimmedNotes = record.notes.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedNotes.isEmpty {
                HStack(alignment: .top, spacing: 10) {
                    RoundedRectangle(cornerRadius: 1, style: .continuous)
                        .fill(TSTheme.border)
                        .frame(width: 2)
                    Text(trimmedNotes)
                        .font(.system(size: 14))
                        .foregroundStyle(TSTheme.inkSecondary)
                        .lineSpacing(4)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.top, 6)
            }
        }
    }

    // MARK: - Collapsible AI Summary & Persistent Action Items

    private var collapsibleSummaryBlock: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        isSummaryExpanded.toggle()
                    }
                } label: {
                    HStack(spacing: 6) {
                        Text("摘要与待办")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(TSTheme.inkPrimary)
                        Image(systemName: isSummaryExpanded ? "chevron.up" : "chevron.down")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(TSTheme.inkTertiary)
                    }
                }
                .buttonStyle(.plain)

                Spacer()

                if let summary = record.summaryText, !summary.isEmpty {
                    Button {
                        TSHaptics.impact(.light)
                        UIPasteboard.general.string = summary
                        flashCopied()
                    } label: {
                        Text("复制摘要")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(TSTheme.inkSecondary)
                    }
                    .buttonStyle(.plain)
                }
            }

            if isSummaryExpanded, let summary = record.summaryText, !summary.isEmpty {
                let lines = summary
                    .components(separatedBy: .newlines)
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                    .filter { !$0.isEmpty }

                VStack(alignment: .leading, spacing: 9) {
                    ForEach(Array(lines.enumerated()), id: \.offset) { _, trimmed in
                        let isActionBullet = trimmed.hasPrefix("- ")
                            || trimmed.hasPrefix("• ")
                            || trimmed.hasPrefix("* ")
                            || trimmed.hasPrefix("[ ]")
                            || trimmed.hasPrefix("- [ ]")
                        if isActionBullet {
                            let cleanLine = cleanSummaryBullet(trimmed)
                            let isDone = record.completedActionItems.contains(cleanLine)
                            Button {
                                TSHaptics.impact(.light)
                                toggleActionItem(cleanLine)
                            } label: {
                                HStack(alignment: .top, spacing: 9) {
                                    Image(systemName: isDone ? "checkmark.circle.fill" : "circle")
                                        .font(.system(size: 15))
                                        .foregroundStyle(isDone ? TSTheme.aiIndigo : TSTheme.inkTertiary)
                                        .padding(.top, 2)
                                    Text(cleanLine)
                                        .font(.system(size: 15))
                                        .strikethrough(isDone)
                                        .foregroundStyle(isDone ? TSTheme.inkTertiary : TSTheme.inkPrimary)
                                        .lineSpacing(4)
                                        .multilineTextAlignment(.leading)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                            }
                            .buttonStyle(.plain)
                        } else {
                            Text(trimmed)
                                .font(.system(size: 15))
                                .foregroundStyle(TSTheme.inkPrimary)
                                .lineSpacing(4)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }

                if let modelName = record.summaryModelName {
                    Text(summaryFootnote(modelName: modelName))
                        .font(.system(size: 12))
                        .foregroundStyle(TSTheme.inkTertiary)
                        .padding(.top, 2)
                }
            }
        }
        .padding(16)
        .background(TSTheme.canvas, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(TSTheme.border, lineWidth: 0.7)
        )
    }

    private func cleanSummaryBullet(_ raw: String) -> String {
        var text = raw
        for prefix in ["- [ ] ", "[ ] ", "- ", "• ", "* "] {
            if text.hasPrefix(prefix) {
                text = String(text.dropFirst(prefix.count))
                break
            }
        }
        return text.trimmingCharacters(in: .whitespaces)
    }

    private func toggleActionItem(_ item: String) {
        if record.completedActionItems.contains(item) {
            record.completedActionItems.remove(item)
        } else {
            record.completedActionItems.insert(item)
        }
        record.updatedAt = Date()
        transcriptStore.saveIfPresent(record)
    }

    private func summaryFootnote(modelName: String) -> String {
        if let sec = record.summaryLatencySeconds {
            return "由 \(modelName) 本地生成 · \(String(format: "%.1fs", sec))"
        }
        return "由 \(modelName) 本地生成"
    }

    // MARK: - Subtle AI Correction Strip

    private var correctionStatusStrip: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Text("已 AI 修正（\(record.correctionStyleLabel ?? "已整理")）")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(TSTheme.aiIndigo)

                Spacer()

                if !record.segments.isEmpty {
                    Button(showingCorrectedBody ? "看时间轴" : "看修正稿") {
                        TSHaptics.impact(.light)
                        withAnimation(.easeInOut(duration: 0.18)) {
                            showingCorrectedBody.toggle()
                        }
                    }
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(TSTheme.inkSecondary)
                    .buttonStyle(.plain)
                }

                Button("对比") {
                    showCompareSheet = true
                }
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(TSTheme.aiIndigo)
                .buttonStyle(.plain)
            }

            if let notices = record.correctionGuardNotices, !notices.isEmpty {
                Text("防改写护栏：\(notices.joined(separator: "；"))")
                    .font(.system(size: 12))
                    .foregroundStyle(TSTheme.inkTertiary)
                    .lineSpacing(2)
            }
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 12)
        .background(TSTheme.aiIndigo.opacity(0.07), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    // MARK: - Continuous Book-Style Transcript Stream

    @ViewBuilder
    private var transcriptStream: some View {
        if showingCorrectedBody && !correctedParagraphs.isEmpty {
            LazyVStack(alignment: .leading, spacing: 14) {
                ForEach(Array(correctedParagraphs.enumerated()), id: \.offset) { _, paragraph in
                    Text(paragraph)
                        .font(.system(size: 16))
                        .foregroundStyle(TSTheme.inkPrimary)
                        .lineSpacing(6)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        } else if !record.segments.isEmpty {
            let activeID = playback.activeSegmentID
            LazyVStack(alignment: .leading, spacing: 2) {
                ForEach(Array(record.segments.enumerated()), id: \.element.id) { index, segment in
                    let color = segment.speakerID.flatMap { speakerColorMap[$0] } ?? TSTheme.inkTertiary
                    TranscriptSegmentRow(
                        segment: segment,
                        isActive: activeID == segment.id,
                        speakerColor: color,
                        hasAudio: hasAudio,
                        onSeek: { startTime in
                            playback.seek(to: startTime, autoPlay: true)
                        },
                        onRenameSpeaker: { id, currentName in
                            renamingSpeakerID = id
                            renamingSpeakerName = currentName
                        }
                    )
                    .equatable()
                }
            }
        } else if !fallbackParagraphs.isEmpty {
            LazyVStack(alignment: .leading, spacing: 14) {
                ForEach(Array(fallbackParagraphs.enumerated()), id: \.offset) { _, paragraph in
                    Text(paragraph)
                        .font(.system(size: 16))
                        .foregroundStyle(TSTheme.inkPrimary)
                        .lineSpacing(6)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        } else {
            Text("暂无转写文本")
                .font(.system(size: 15))
                .foregroundStyle(TSTheme.inkTertiary)
                .padding(.vertical, 24)
        }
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

    // MARK: - Actions

    private func export(format: ExportFormat) {
        let preferCorrected = record.hasCorrection
        if let url = try? TranscriptExporter.writeTemporaryFile(for: record, format: format, preferCorrected: preferCorrected) {
            exportItemURL = url
            showShareSheet = true
        }
    }

    private func flashCopied() {
        withAnimation(.easeOut(duration: 0.18)) { copiedToast = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            withAnimation(.easeIn(duration: 0.18)) { copiedToast = false }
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
                try Task.checkCancellation()
                guard var latest = transcriptStore.records.first(where: { $0.id == record.id }) else { return }
                entitlementManager.consumeCorrectionQuotaIfNeeded()
                latest.applyCorrection(result)
                guard transcriptStore.saveIfPresent(latest) else { return }
                if isEditing {
                    record.applyCorrection(result)
                } else {
                    record = transcriptStore.records.first(where: { $0.id == record.id }) ?? latest
                }
                showingCorrectedBody = true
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
                guard var latest = transcriptStore.records.first(where: { $0.id == record.id }) else {
                    isDiarizing = false
                    return
                }
                // 说话人写进 store 中的最新记录，避免覆盖区分期间写入的修正、摘要或编辑。
                for item in result {
                    if let index = latest.segments.firstIndex(where: { $0.id == item.id }) {
                        latest.segments[index].speakerID = item.speakerID
                        latest.segments[index].speakerLabel = item.speakerLabel
                    }
                }
                latest.updatedAt = Date()
                guard transcriptStore.saveIfPresent(latest) else {
                    isDiarizing = false
                    return
                }
                if isEditing {
                    for item in result {
                        if let index = record.segments.firstIndex(where: { $0.id == item.id }) {
                            record.segments[index].speakerID = item.speakerID
                            record.segments[index].speakerLabel = item.speakerLabel
                        }
                    }
                } else {
                    record = transcriptStore.records.first(where: { $0.id == record.id }) ?? latest
                }
                isDiarizing = false
                showingCorrectedBody = false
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
                try Task.checkCancellation()
                guard var latest = transcriptStore.records.first(where: { $0.id == record.id }) else { return }
                entitlementManager.consumeCorrectionQuotaIfNeeded()
                latest.applySummary(result)
                guard transcriptStore.saveIfPresent(latest) else { return }
                if isEditing {
                    record.applySummary(result)
                } else {
                    record = transcriptStore.records.first(where: { $0.id == record.id }) ?? latest
                }
                isSummaryExpanded = true
            } catch is CancellationError {
                return
            } catch {
                correctionError = error.localizedDescription
            }
        }
    }
}

// MARK: - AI Actions Sheet

private struct AIActionsSheet: View {
    let record: TranscriptRecord
    let hasAudio: Bool
    let isPro: Bool
    let remainingFreeCorrections: Int
    let dailyFreeLimit: Int
    let customPrompts: [CustomPrompt]
    @Binding var selectedMode: CorrectionMode
    @Binding var selectedCustomPromptID: UUID?
    let isCorrecting: Bool
    let isSummarizing: Bool
    let isDiarizing: Bool
    let onRunCorrection: () -> Void
    let onRunSummary: () -> Void
    let onRunDiarization: () -> Void
    let onClearSpeakers: () -> Void
    let onRenameSpeaker: (String, String) -> Void
    let onRequestPro: (ProFeature) -> Void

    @Environment(\.dismiss) private var dismiss

    private var isBusy: Bool {
        isCorrecting || isSummarizing || isDiarizing
    }

    private var hasText: Bool {
        !record.fullText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        NavigationStack {
            List {
                // 1. Style Correction
                Section {
                    ForEach(CorrectionMode.allCases) { mode in
                        let isSelected = selectedCustomPromptID == nil && selectedMode == mode
                        Button {
                            TSHaptics.impact(.light)
                            selectedCustomPromptID = nil
                            selectedMode = mode
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(mode.titleZH)
                                        .font(.subheadline.weight(.medium))
                                        .foregroundStyle(TSTheme.inkPrimary)
                                    Text(mode.subtitleZH)
                                        .font(.caption)
                                        .foregroundStyle(TSTheme.inkSecondary)
                                }
                                Spacer()
                                if isSelected {
                                    Image(systemName: "checkmark")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(TSTheme.aiIndigo)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                    }

                    ForEach(customPrompts) { prompt in
                        let isSelected = isPro && selectedCustomPromptID == prompt.id
                        Button {
                            TSHaptics.impact(.light)
                            if isPro {
                                selectedCustomPromptID = prompt.id
                            } else {
                                onRequestPro(.customPrompts)
                            }
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 6) {
                                        Text(prompt.name)
                                            .font(.subheadline.weight(.medium))
                                            .foregroundStyle(TSTheme.inkPrimary)
                                        if !isPro {
                                            Text("Pro")
                                                .font(.caption2.weight(.semibold))
                                                .foregroundStyle(TSTheme.aiIndigo)
                                        }
                                    }
                                    Text("自定义提示词")
                                        .font(.caption)
                                        .foregroundStyle(TSTheme.inkSecondary)
                                }
                                Spacer()
                                if isSelected {
                                    Image(systemName: "checkmark")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(TSTheme.aiIndigo)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                    }

                    Button {
                        TSHaptics.impact(.light)
                        onRunCorrection()
                    } label: {
                        HStack {
                            Spacer()
                            Label("一键 AI 整理", systemImage: "sparkles")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.white)
                            Spacer()
                        }
                        .padding(.vertical, 6)
                    }
                    .listRowBackground(TSTheme.aiIndigo)
                    .disabled(isBusy || !hasText)
                } header: {
                    Text("本地 AI 修正与风格")
                } footer: {
                    if !isPro {
                        Text("免费版今日剩余 \(remainingFreeCorrections)/\(dailyFreeLimit) 次本地 AI 整理。")
                    }
                }

                // 2. Summary & Action Items
                Section("摘要与待办") {
                    Button {
                        TSHaptics.impact(.light)
                        onRunSummary()
                    } label: {
                        Label(
                            record.hasSummary ? "重新生成摘要与待办" : "生成摘要与待办",
                            systemImage: "text.badge.checkmark"
                        )
                        .foregroundStyle(TSTheme.inkPrimary)
                    }
                    .disabled(isBusy || !hasText)
                }

                // 3. On-Device Speaker Diarization
                Section {
                    Button {
                        TSHaptics.impact(.light)
                        onRunDiarization()
                    } label: {
                        Label(
                            record.speakers.isEmpty ? "开始区分说话人" : "重新区分说话人",
                            systemImage: "person.2.wave.2"
                        )
                        .foregroundStyle(TSTheme.inkPrimary)
                    }
                    .disabled(isBusy || !hasAudio || record.segments.isEmpty)

                    ForEach(record.speakers) { speaker in
                        Button {
                            onRenameSpeaker(speaker.id, speaker.label)
                        } label: {
                            HStack {
                                Text(speaker.label)
                                    .foregroundStyle(TSTheme.inkPrimary)
                                Spacer()
                                Text("\(speaker.segmentCount) 段")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(TSTheme.inkTertiary)
                                Image(systemName: "pencil")
                                    .font(.caption)
                                    .foregroundStyle(TSTheme.inkTertiary)
                            }
                        }
                    }

                    if !record.speakers.isEmpty {
                        Button("清除说话人标记", role: .destructive) {
                            onClearSpeakers()
                        }
                        .disabled(isBusy)
                    }
                } header: {
                    Text("端侧说话人区分")
                } footer: {
                    if !hasAudio || record.segments.isEmpty {
                        Text("需要保留原始音频和带时间戳的转写分段。")
                    } else if !record.speakers.isEmpty {
                        Text("点击任意说话人可重命名并整篇同步。")
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("AI 整理与分析")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }
}

// MARK: - Original vs AI Corrected Comparison Sheet

private struct OriginalCompareSheet: View {
    let record: TranscriptRecord
    let correctedParagraphs: [String]
    let originalParagraphs: [String]
    let onCopy: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 20) {
                    if let notices = record.correctionGuardNotices, !notices.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("防改写护栏")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(TSTheme.inkSecondary)
                            ForEach(notices, id: \.self) { notice in
                                Text("• \(notice)")
                                    .font(.caption)
                                    .foregroundStyle(TSTheme.inkSecondary)
                            }
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(TSTheme.surfaceSecondary, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }

                    if record.hasCorrection {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text("AI 修正稿（\(record.correctionStyleLabel ?? "已整理")）")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(TSTheme.aiIndigo)
                                Spacer()
                                Button("复制") {
                                    if let text = record.correctedText { onCopy(text) }
                                }
                                .font(.caption.weight(.medium))
                                .foregroundStyle(TSTheme.aiIndigo)
                            }

                            ForEach(Array(correctedParagraphs.enumerated()), id: \.offset) { _, paragraph in
                                Text(paragraph)
                                    .font(.system(size: 15))
                                    .foregroundStyle(TSTheme.inkPrimary)
                                    .lineSpacing(5)
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }

                            if let modelName = record.correctionModelName {
                                Text(correctionFootnote(modelName: modelName))
                                    .font(.caption2)
                                    .foregroundStyle(TSTheme.inkTertiary)
                            }
                        }

                        Divider()
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("原始语音转写")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(TSTheme.inkSecondary)
                            Spacer()
                            Button("复制原文") {
                                onCopy(record.fullText)
                            }
                            .font(.caption.weight(.medium))
                            .foregroundStyle(TSTheme.inkSecondary)
                        }

                        ForEach(Array(originalParagraphs.enumerated()), id: \.offset) { _, paragraph in
                            Text(paragraph)
                                .font(.system(size: 15))
                                .foregroundStyle(TSTheme.inkSecondary)
                                .lineSpacing(5)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                .padding(20)
            }
            .background(TSTheme.surface.ignoresSafeArea())
            .navigationTitle("原文与修正对比")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }

    private func correctionFootnote(modelName: String) -> String {
        if let sec = record.correctionLatencySeconds {
            return "由 \(modelName) 本地修正 · \(String(format: "%.1fs", sec))"
        }
        return "由 \(modelName) 本地修正"
    }
}

// MARK: - Folder & Tags Organization Sheet

private struct DetailOrganizationSheet: View {
    @Binding var record: TranscriptRecord
    let transcriptStore: TranscriptStore
    @Environment(\.dismiss) private var dismiss

    @State private var folderID: UUID?
    @State private var tags: [String] = []
    @State private var newTags = ""
    @State private var newFolderName = ""
    @State private var loaded = false

    var body: some View {
        NavigationStack {
            Form {
                Section("所属文件夹") {
                    Picker("文件夹", selection: $folderID) {
                        Text("未归档").tag(UUID?.none)
                        ForEach(transcriptStore.folders) { folder in
                            Text(folder.name).tag(Optional(folder.id))
                        }
                    }
                    HStack {
                        TextField("新建文件夹并选择", text: $newFolderName)
                        Button("创建") {
                            if let folder = transcriptStore.createFolder(name: newFolderName) {
                                folderID = folder.id
                                newFolderName = ""
                            }
                        }
                        .disabled(newFolderName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }

                Section("标签") {
                    HStack {
                        TextField("添加标签（逗号或空格分隔）", text: $newTags)
                            .onSubmit { appendTypedTags() }
                        Button("添加") { appendTypedTags() }
                            .disabled(newTags.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }

                    if !tags.isEmpty {
                        ForEach(tags, id: \.self) { tag in
                            HStack {
                                Text("#\(tag)")
                                    .foregroundStyle(TSTheme.inkPrimary)
                                Spacer()
                                Button(role: .destructive) {
                                    tags.removeAll { $0 == tag }
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .foregroundStyle(TSTheme.inkTertiary)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }

                let suggestions = transcriptStore.allTags.filter { !tags.contains($0) }
                if !suggestions.isEmpty {
                    Section("已有标签") {
                        ForEach(suggestions, id: \.self) { tag in
                            Button {
                                tags = TranscriptOrganization.normalizeTags(tags + [tag])
                            } label: {
                                Label(tag, systemImage: "plus.circle")
                            }
                        }
                    }
                }
            }
            .navigationTitle("归档与标签")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") {
                        transcriptStore.organizationError = nil
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        appendTypedTags()
                        record.folderID = transcriptStore.folder(id: folderID)?.id
                        record.tags = TranscriptOrganization.normalizeTags(tags)
                        record.updatedAt = Date()
                        transcriptStore.saveIfPresent(record)
                        transcriptStore.organizationError = nil
                        dismiss()
                    }
                }
            }
            .onAppear {
                guard !loaded else { return }
                loaded = true
                folderID = transcriptStore.folder(id: record.folderID)?.id
                tags = record.tags
            }
        }
    }

    private func appendTypedTags() {
        tags = TranscriptOrganization.normalizeTags(tags + TranscriptOrganization.parseTags(newTags))
        newTags = ""
    }
}

// MARK: - Export Format Sheet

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
        case .pdf: return ("doc.fill", "中文排版，含摘要、待办与时间戳")
        case .docx: return ("doc.text.fill", "标准 Word 文档，便于办公审阅")
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section("快捷复制") {
                    if let corrected = record.correctedText, !corrected.isEmpty {
                        Button {
                            onCopy(corrected)
                        } label: {
                            Label("复制 AI 修正版", systemImage: "sparkles")
                                .foregroundStyle(TSTheme.inkPrimary)
                        }
                    }
                    if let summary = record.summaryText, !summary.isEmpty {
                        Button {
                            onCopy(summary)
                        } label: {
                            Label("复制摘要与待办", systemImage: "list.bullet.rectangle")
                                .foregroundStyle(TSTheme.inkPrimary)
                        }
                    }
                    Button {
                        onCopy(record.fullText)
                    } label: {
                        Label("复制原始转写", systemImage: "doc.on.doc")
                            .foregroundStyle(TSTheme.inkPrimary)
                    }
                }

                Section("导出文件") {
                    ForEach(ExportFormat.allCases) { fmt in
                        let info = meta(for: fmt)
                        let locked = fmt.requiresPro && !isPro
                        Button {
                            onExport(fmt)
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: info.icon)
                                    .font(.subheadline)
                                    .foregroundStyle(TSTheme.inkSecondary)
                                    .frame(width: 24)

                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 6) {
                                        Text(fmt.rawValue.uppercased())
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(TSTheme.inkPrimary)
                                        if locked {
                                            Text("Pro")
                                                .font(.caption2.weight(.semibold))
                                                .foregroundStyle(TSTheme.aiIndigo)
                                        }
                                    }
                                    Text(info.desc)
                                        .font(.caption)
                                        .foregroundStyle(TSTheme.inkSecondary)
                                }

                                Spacer()

                                Image(systemName: locked ? "lock" : "square.and.arrow.up")
                                    .font(.caption)
                                    .foregroundStyle(TSTheme.inkTertiary)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("导出与分享")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("关闭") { dismiss() }
                }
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

// MARK: - Sticky Restrained Audio Player Bar
//
// Isolated leaf view so that only this bar observes high-frequency playback.currentTime.
// TranscriptDetailView and TranscriptSegmentRow never read currentTime.

private struct AudioPlayerHeaderView: View {
    let playback: AudioPlaybackService
    let audioURL: URL?
    let fallbackDuration: Double
    let rates: [Float]

    /// Real amplitude samples extracted from the recording. Empty until loaded
    /// (or when the file is missing), in which case RealAudioWaveformView draws a flat line.
    @State private var waveformSamples: [Float] = []

    var body: some View {
        let effectiveDuration = max(1, playback.duration > 0 ? playback.duration : fallbackDuration)
        VStack(spacing: 8) {
            HStack(spacing: 12) {
                Button {
                    TSHaptics.impact(.light)
                    playback.togglePlayPause()
                } label: {
                    ZStack {
                        Circle()
                            .fill(TSTheme.inkPrimary)
                            .frame(width: 34, height: 34)
                        Image(systemName: playback.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(TSTheme.surface)
                            .offset(x: playback.isPlaying ? 0 : 1)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(playback.isPlaying ? "暂停播放" : "开始播放")

                RealAudioWaveformView(
                    samples: waveformSamples,
                    currentTime: playback.currentTime,
                    duration: effectiveDuration,
                    onSeek: { time in
                        playback.seek(to: min(effectiveDuration, max(0, time)), autoPlay: playback.isPlaying)
                    },
                    compact: true
                )

                Menu {
                    ForEach(rates, id: \.self) { rate in
                        Button("\(String(format: "%.2gx", rate))") {
                            playback.playbackRate = rate
                        }
                    }
                } label: {
                    Text("\(String(format: "%.2gx", playback.playbackRate))")
                        .font(.system(size: 12, weight: .semibold).monospacedDigit())
                        .foregroundStyle(TSTheme.inkSecondary)
                        .frame(minWidth: 32, alignment: .trailing)
                }
                .accessibilityLabel("播放倍速")
            }

            HStack(spacing: 16) {
                Text("\(TranscriptExporter.formatClock(playback.currentTime)) / \(TranscriptExporter.formatClock(effectiveDuration))")
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(TSTheme.inkTertiary)

                Spacer()

                Button {
                    TSHaptics.impact(.light)
                    playback.seek(to: max(0, playback.currentTime - 15), autoPlay: playback.isPlaying)
                } label: {
                    Image(systemName: "gobackward.15")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(TSTheme.inkSecondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("后退 15 秒")

                Button {
                    TSHaptics.impact(.light)
                    playback.seek(to: min(effectiveDuration, playback.currentTime + 15), autoPlay: playback.isPlaying)
                } label: {
                    Image(systemName: "goforward.15")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(TSTheme.inkSecondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("前进 15 秒")
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .background(TSTheme.surface)
        .task(id: audioURL) {
            guard let audioURL else {
                waveformSamples = []
                return
            }
            let samples = await AudioWaveformExtractor.waveform(for: audioURL)
            guard !Task.isCancelled else { return }
            waveformSamples = samples
        }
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
