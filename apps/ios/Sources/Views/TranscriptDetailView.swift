import SwiftUI
import UIKit

struct TranscriptDetailView: View {
    private enum DetailTab: String, CaseIterable, Identifiable {
        case polished = "整理稿"
        case original = "原文"
        case summary = "摘要"

        var id: String { rawValue }
    }

    /// Lightweight quick-style preset shown as 1-tap horizontal capsules on the 整理稿 tab
    /// and inside the 换风格 sheet.
    fileprivate struct QuickStyleOption: Identifiable, Equatable {
        enum Kind: Equatable {
            case builtInMode(CorrectionMode)
            case builtInPrompt(name: String, instruction: String)
            case customPrompt(CustomPrompt)
        }

        let id: String
        let title: String
        let subtitle: String
        let kind: Kind
        let requiresPro: Bool
    }

    let transcriptStore: TranscriptStore
    @Bindable var modelManager: ModelManager
    let correctionService: TranscriptCorrectionService
    let vocabularyStore: CustomVocabularyStore
    let promptStore: CustomPromptStore
    @Bindable var entitlementManager: EntitlementManager
    let openModelsTab: () -> Void
    let recordingSession: RecordingSessionController?

    @Environment(\.dismiss) private var dismiss
    @Environment(RecordingSessionController.self) private var envRecordingSession: RecordingSessionController?

    @State private var record: TranscriptRecord
    @State private var playback = AudioPlaybackService()

    // Tabs & in-place editing
    @State private var selectedTab: DetailTab
    @State private var userManuallySelectedTab = false
    @State private var isEditing = false
    @State private var editingDraft = ""
    @State private var isRenamingTitle = false
    @State private var titleDraft = ""

    // Feedback & sheets
    @State private var copiedToast = false
    @State private var shareItems: [Any] = []
    @State private var showShareSheet = false
    @State private var showExportSheet = false
    @State private var showStyleSheet = false
    @State private var showCompareSheet = false
    @State private var showOrganizationSheet = false
    @State private var showDeleteConfirm = false
    @State private var showToolsSheet = false
    @State private var showPaywall = false
    @State private var paywallFeature: ProFeature?
    @State private var showNeedModelAlert = false

    // AI / Diarization tasks & 1.5.1 deletion guard
    @State private var selectedMode: CorrectionMode
    @State private var selectedCustomPromptID: UUID?
    @State private var correctionTask: Task<Void, Never>?
    @State private var summaryTask: Task<Void, Never>?
    @State private var diarizationTask: Task<Void, Never>?
    @State private var isDiarizing = false
    @State private var correctionError: String?
    @State private var skippedBackgroundCorrection = false
    /// 本页已删除该记录后，不再允许任何保存把它写回。
    @State private var isDeleted = false

    // Speaker renaming
    @State private var renamingSpeakerID: String?
    @State private var renamingSpeakerName = ""

    // Cached, derived presentation data. Rebuilt only when record changes, never on playback ticks.
    @State private var audioAvailable = false
    @State private var speakerColorMap: [String: Color] = [:]
    @State private var correctedParagraphs: [String] = []
    @State private var originalParagraphs: [String] = []

    init(
        record: TranscriptRecord,
        transcriptStore: TranscriptStore,
        modelManager: ModelManager,
        correctionService: TranscriptCorrectionService,
        vocabularyStore: CustomVocabularyStore,
        promptStore: CustomPromptStore,
        entitlementManager: EntitlementManager,
        openModelsTab: @escaping () -> Void,
        recordingSession: RecordingSessionController? = nil
    ) {
        self.transcriptStore = transcriptStore
        self.modelManager = modelManager
        self.correctionService = correctionService
        self.vocabularyStore = vocabularyStore
        self.promptStore = promptStore
        self.entitlementManager = entitlementManager
        self.openModelsTab = openModelsTab
        self.recordingSession = recordingSession
        self._record = State(initialValue: record)
        // P0 #2: 只要已有整理稿，打开详情页默认直接停在「整理稿」；否则默认停在「原文」。
        self._selectedTab = State(initialValue: record.hasCorrection ? .polished : .original)
        self._selectedMode = State(initialValue: record.correctionMode ?? modelManager.defaultCorrectionMode)
        self._selectedCustomPromptID = State(initialValue: modelManager.selectedCustomPromptID)
        self._audioAvailable = State(initialValue: transcriptStore.audioURL(for: record) != nil)
    }

    // MARK: - Derived Helpers

    private var activeRecordingSession: RecordingSessionController? {
        recordingSession ?? envRecordingSession
    }

    private var hasAudio: Bool {
        audioAvailable
    }

    private var isAIBusy: Bool {
        correctionService.isCorrecting || correctionService.isSummarizing
    }

    private var showAIStatusStrip: Bool {
        isAIBusy && !skippedBackgroundCorrection
    }

    private var hasSourceText: Bool {
        !record.fullText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Text copied or shared when tapping the primary 「复制」/「分享」 buttons on the current tab.
    private var currentTabCopyText: String {
        switch selectedTab {
        case .polished:
            if let corrected = record.correctedText?.trimmingCharacters(in: .whitespacesAndNewlines), !corrected.isEmpty {
                return corrected
            }
            return record.fullText
        case .original:
            if !record.speakers.isEmpty {
                return record.speakerTranscript
            }
            return record.fullText
        case .summary:
            if let summary = record.summaryText?.trimmingCharacters(in: .whitespacesAndNewlines), !summary.isEmpty {
                return summary
            }
            if let corrected = record.correctedText?.trimmingCharacters(in: .whitespacesAndNewlines), !corrected.isEmpty {
                return corrected
            }
            return record.fullText
        }
    }

    private var compactMetadataText: String {
        var parts: [String] = [
            record.createdAt.formatted(date: .abbreviated, time: .shortened),
            TranscriptExporter.formatClock(record.duration),
        ]
        if !record.speakers.isEmpty {
            parts.append("\(record.speakers.count) 位说话人")
        }
        return parts.joined(separator: " · ")
    }

    private var quickStyleOptions: [QuickStyleOption] {
        var options: [QuickStyleOption] = [
            QuickStyleOption(
                id: "mode.cleanSpeech",
                title: "清爽口语",
                subtitle: CorrectionMode.cleanSpeech.subtitleZH,
                kind: .builtInMode(.cleanSpeech),
                requiresPro: false
            ),
            QuickStyleOption(
                id: "preset.wechat",
                title: "微信消息",
                subtitle: "去掉口癖与赘述，整理为自然简洁、适合直接发送的聊天文字",
                kind: .builtInPrompt(
                    name: "微信消息",
                    instruction: "将语音转写整理为自然、简洁、适合直接发微信聊天的口语消息。修正错别字与标点，去除口癖、重复与废话，保留说话人原意与亲切口吻，不分过多层级标题，严禁编造原文未提及的信息。"
                ),
                requiresPro: false
            ),
            QuickStyleOption(
                id: "mode.polished",
                title: "书面整理",
                subtitle: CorrectionMode.polished.subtitleZH,
                kind: .builtInMode(.polished),
                requiresPro: false
            ),
            QuickStyleOption(
                id: "mode.lightFix",
                title: "轻量纠错",
                subtitle: CorrectionMode.lightFix.subtitleZH,
                kind: .builtInMode(.lightFix),
                requiresPro: false
            ),
        ]

        let meetingTemplate = promptStore.prompts.first { $0.name == "会议纪要" }
        options.append(
            QuickStyleOption(
                id: "preset.meeting",
                title: "会议纪要",
                subtitle: "提炼核心议题、关键结论与下一步行动项",
                kind: .builtInPrompt(
                    name: "会议纪要",
                    instruction: meetingTemplate?.instruction
                        ?? "将语音转写整理为结构清晰的会议纪要，包含：核心议题、关键结论与下一步行动项；修正错别字并去除口语废话，严禁编造原文未提及的信息。"
                ),
                requiresPro: false
            )
        )

        let todoTemplate = promptStore.prompts.first { $0.name.contains("待办") }
        options.append(
            QuickStyleOption(
                id: "preset.todo",
                title: "待办清单",
                subtitle: "提取明确行动项、责任人与时间节点",
                kind: .builtInPrompt(
                    name: "待办清单",
                    instruction: todoTemplate?.instruction
                        ?? "从语音转写中提取所有待办事项、责任人（如有）与时间节点，按清晰的行动清单格式输出，去除无关闲聊，严禁虚构内容。"
                ),
                requiresPro: false
            )
        )

        // Append user-created custom prompts
        for prompt in promptStore.prompts where prompt.name != "会议纪要" && !prompt.name.contains("待办") {
            options.append(
                QuickStyleOption(
                    id: "custom.\(prompt.id.uuidString)",
                    title: prompt.name,
                    subtitle: "自定义风格提示词",
                    kind: .customPrompt(prompt),
                    requiresPro: !prompt.isBuiltInTemplate
                )
            )
        }
        return options
    }

    private func isActiveStyle(_ option: QuickStyleOption) -> Bool {
        guard record.hasCorrection else { return false }
        let label = record.correctionStyleLabel
        switch option.kind {
        case .builtInMode(let mode):
            return record.customPromptName == nil && record.correctionMode == mode
        case .builtInPrompt(let name, _):
            return label == name || (name == "待办清单" && label == "待办提炼")
        case .customPrompt(let prompt):
            return label == prompt.name
        }
    }

    /// Recomputes cached derived data from the current record (speaker colors, paragraph splits, timeline).
    private func rebuildDerivedData() {
        var colors: [String: Color] = [:]
        var order = 0
        for segment in record.segments {
            guard let id = segment.speakerID, colors[id] == nil else { continue }
            colors[id] = TSTheme.speakerDot(at: order)
            order += 1
        }
        speakerColorMap = colors
        playback.setSegments(record.segments)
        correctedParagraphs = TranscriptParagraphSplitter.split(record.correctedText ?? "")
        originalParagraphs = TranscriptParagraphSplitter.split(record.fullText)
    }

    /// Syncs background updates (e.g. post-recording auto AI correction) from TranscriptStore
    /// without clobbering in-progress manual edits.
    private func syncFromStoreIfNeeded(_ records: [TranscriptRecord]) {
        guard !isEditing, !isDeleted else { return }
        guard let latest = records.first(where: { $0.id == record.id }) else { return }
        let hasMeaningfulUpdate = latest.updatedAt > record.updatedAt
            || latest.correctedText != record.correctedText
            || latest.summaryText != record.summaryText
            || latest.title != record.title
            || latest.isPinned != record.isPinned
        guard hasMeaningfulUpdate else { return }

        let gainedCorrection = !record.hasCorrection && latest.hasCorrection
        record = latest
        if gainedCorrection && !playback.isPlaying && !userManuallySelectedTab && !skippedBackgroundCorrection {
            selectedTab = .polished
        }
    }

    // MARK: - Body

    var body: some View {
        VStack(spacing: 0) {
            compactHeader
            tabScrollContent
        }
        .background(TSTheme.readingCanvas.ignoresSafeArea())
        .preference(key: TSHideDockPreferenceKey.self, value: true)
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                moreActionsMenu
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            bottomDockedBar
        }
        .overlay(alignment: .top) {
            if copiedToast {
                Text("已复制")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(TSTheme.surface)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(TSTheme.inkPrimary.opacity(0.92), in: Capsule())
                    .padding(.top, 8)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .sheet(isPresented: $showStyleSheet) {
            StylePickerSheet(
                options: quickStyleOptions,
                currentStyleLabel: record.correctionStyleLabel,
                isPro: entitlementManager.isPro,
                remainingFreeCorrections: entitlementManager.remainingFreeCorrectionsToday,
                dailyFreeLimit: entitlementManager.quotaTracker.dailyLimit,
                isBusy: isAIBusy,
                hasText: hasSourceText,
                onSelectOption: { option in
                    showStyleSheet = false
                    runQuickStyle(option)
                },
                onOpenCustomPrompts: {
                    showStyleSheet = false
                    showToolsSheet = true
                },
                onRequestPro: { feature in
                    showStyleSheet = false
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
            if !shareItems.isEmpty {
                ActivityShareSheet(items: shareItems)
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
                deleteCurrentRecord()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("删除后将同时移除本地音频与转写文本，且无法恢复。")
        }
        .alert("重命名标题", isPresented: $isRenamingTitle) {
            TextField("输入标题", text: $titleDraft)
            Button("取消", role: .cancel) {}
            Button("保存") {
                commitTitleRename()
            }
        }
        .alert("重命名说话人", isPresented: Binding(get: { renamingSpeakerID != nil }, set: { if !$0 { renamingSpeakerID = nil } })) {
            TextField("说话人名称", text: $renamingSpeakerName)
            Button("取消", role: .cancel) { renamingSpeakerID = nil }
            Button("保存") {
                if let id = renamingSpeakerID, !isDeleted, record.renameSpeaker(id: id, to: renamingSpeakerName) {
                    record.updatedAt = Date()
                    transcriptStore.saveIfPresent(record)
                }
                renamingSpeakerID = nil
            }
        } message: {
            Text("整篇转录中该说话人的所有分段都会同步更新。")
        }
        .alert("尚未准备离线整理模型", isPresented: $showNeedModelAlert) {
            Button("去准备") { openModelsTab() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("请先在设置中下载离线整理模型，即可完全在本地完成 AI 整理与摘要。")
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
        .onChange(of: isAIBusy) { _, busy in
            if !busy {
                skippedBackgroundCorrection = false
            }
        }
        .onChange(of: selectedTab) { _, _ in
            if isEditing {
                commitInlineEdit()
            }
        }
        .onDisappear {
            if isEditing {
                commitInlineEdit()
            }
            if isDeleted {
                correctionTask?.cancel()
                summaryTask?.cancel()
            }
            diarizationTask?.cancel()
            isDiarizing = false
            playback.stop()
        }
    }

    // MARK: - Top Compact Header (Gives 70%+ First Screen Back to Reading)

    private var compactHeader: some View {
        VStack(alignment: .leading, spacing: 8) {
            // 1. Single-line tappable compact title (18pt Semibold)
            Button {
                TSHaptics.impact(.light)
                titleDraft = record.title
                isRenamingTitle = true
            } label: {
                HStack(spacing: 6) {
                    Text(record.title.isEmpty ? "未命名记录" : record.title)
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(TSTheme.inkPrimary)
                        .lineLimit(1)
                        .truncationMode(.tail)

                    Image(systemName: "pencil")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(TSTheme.inkTertiary)

                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("重命名标题 \(record.title)")

            // 2. Single-line compact metadata + optional restrained AI style tag
            HStack(spacing: 8) {
                Text(compactMetadataText)
                    .font(.system(size: 12))
                    .foregroundStyle(TSTheme.inkTertiary)
                    .lineLimit(1)

                if record.hasCorrection, let styleLabel = record.correctionStyleLabel {
                    Text(styleLabel)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(TSTheme.inkSecondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(TSTheme.fill, in: Capsule())
                        .lineLimit(1)
                }

                Spacer(minLength: 0)
            }

            // 3. Native 3-segment control: 整理稿 · 原文 · 摘要
            Picker("查看模式", selection: Binding(
                get: { selectedTab },
                set: { newTab in
                    userManuallySelectedTab = true
                    selectedTab = newTab
                }
            )) {
                ForEach(DetailTab.allCases) { tab in
                    Text(tab.rawValue).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .padding(.top, 2)

            // 4. P0 #5 & #6: 36pt restrained background AI status strip with real working 「跳过」
            if showAIStatusStrip {
                BackgroundAIStatusStrip(
                    correctionService: correctionService,
                    onSkip: { skipOngoingAI() }
                )
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(.horizontal, TSTheme.pageMargin)
        .padding(.top, 6)
        .padding(.bottom, 10)
        .background(TSTheme.readingCanvas)
        .animation(.easeInOut(duration: 0.2), value: showAIStatusStrip)
    }

    // MARK: - Top-Right Low-Frequency Overflow Menu

    private var moreActionsMenu: some View {
        Menu {
            Button {
                titleDraft = record.title
                isRenamingTitle = true
            } label: {
                Label("重命名标题", systemImage: "pencil")
            }

            if hasAudio && !record.segments.isEmpty {
                Button {
                    startDiarization()
                } label: {
                    Label(
                        isDiarizing ? "正在识别说话人…" : (record.speakers.isEmpty ? "识别说话人" : "重新识别说话人"),
                        systemImage: "person.2.wave.2"
                    )
                }
                .disabled(isDiarizing || isAIBusy)
            }

            if !record.speakers.isEmpty {
                Menu {
                    ForEach(record.speakers) { speaker in
                        Button {
                            renamingSpeakerID = speaker.id
                            renamingSpeakerName = speaker.label
                        } label: {
                            Label("\(speaker.label)（\(speaker.segmentCount) 段）", systemImage: "person")
                        }
                    }
                    Divider()
                    Button(role: .destructive) {
                        guard !isDeleted else { return }
                        record.clearSpeakers()
                        record.updatedAt = Date()
                        transcriptStore.saveIfPresent(record)
                    } label: {
                        Label("清除说话人标记", systemImage: "person.slash")
                    }
                } label: {
                    Label("重命名说话人", systemImage: "person.text.rectangle")
                }
            }

            Button {
                showOrganizationSheet = true
            } label: {
                Label("移至文件夹与标签", systemImage: "folder")
            }

            Button {
                guard !isDeleted else { return }
                transcriptStore.togglePin(record)
                record.isPinned.toggle()
                TSHaptics.impact(.light)
            } label: {
                Label(record.isPinned ? "取消置顶" : "置顶记录", systemImage: record.isPinned ? "pin.slash" : "pin")
            }

            Button {
                showExportSheet = true
            } label: {
                Label("导出 PDF / DOCX / SRT…", systemImage: "doc.badge.arrow.up")
            }

            if record.hasCorrection {
                Button {
                    showCompareSheet = true
                } label: {
                    Label("对比原文", systemImage: "doc.on.doc")
                }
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
                .font(.system(size: 17))
                .foregroundStyle(TSTheme.inkSecondary)
        }
        .accessibilityLabel("更多操作")
    }

    // MARK: - Bottom Docked Mini Waveform Player + 4 Primary Labeled Actions

    private var bottomDockedBar: some View {
        VStack(spacing: 0) {
            Rectangle()
                .fill(TSTheme.separator.opacity(0.75))
                .frame(height: 0.5)

            if hasAudio && !isEditing {
                MiniAudioWaveformPlayerBar(
                    playback: playback,
                    audioURL: transcriptStore.audioURL(for: record),
                    fallbackDuration: record.duration
                )

                Rectangle()
                    .fill(TSTheme.separator.opacity(0.45))
                    .frame(height: 0.5)
                    .padding(.horizontal, 16)
            }

            DetailActionToolbar(
                isEditing: isEditing,
                justCopied: copiedToast,
                isAIBusy: isAIBusy,
                onCopy: { copyCurrentTab() },
                onChangeStyle: { showStyleSheet = true },
                onToggleEdit: { toggleInlineEdit() },
                onShare: { shareCurrentTab() }
            )
        }
        .background(TSTheme.surface)
        .tsFloatingShadow()
    }

    // MARK: - Tab Reading Content

    private var tabScrollContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if isEditing {
                    inlineEditorView
                } else {
                    switch selectedTab {
                    case .polished:
                        polishedTabContent
                    case .original:
                        originalTabContent
                    case .summary:
                        summaryTabContent
                    }
                }
            }
            .padding(.horizontal, TSTheme.pageMargin)
            .padding(.top, 8)
            .padding(.bottom, 28)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    // MARK: - Tab 1: 整理稿

    @ViewBuilder
    private var polishedTabContent: some View {
        if record.hasCorrection {
            // 1-tap horizontal quick-style capsules
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(quickStyleOptions) { option in
                        let active = isActiveStyle(option)
                        Button {
                            TSHaptics.impact(.light)
                            runQuickStyle(option)
                        } label: {
                            Text(option.title)
                                .font(.system(size: 13, weight: active ? .semibold : .medium))
                                .foregroundStyle(active ? .white : TSTheme.inkSecondary)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(
                                    active ? TSTheme.record : TSTheme.fill,
                                    in: Capsule()
                                )
                        }
                        .buttonStyle(.plain)
                        .disabled(isAIBusy || !hasSourceText)
                        .opacity((isAIBusy || !hasSourceText) ? 0.5 : 1)
                    }
                }
                .padding(.vertical, 2)
            }

            // Book-level reading typography (16.5pt, 7pt line spacing, selectable)
            LazyVStack(alignment: .leading, spacing: 14) {
                ForEach(Array(correctedParagraphs.enumerated()), id: \.offset) { _, paragraph in
                    Text(paragraph)
                        .font(.system(size: 16.5))
                        .foregroundStyle(TSTheme.inkPrimary)
                        .lineSpacing(7)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(.top, 4)

            if let notices = record.correctionGuardNotices, !notices.isEmpty {
                Text("防改写护栏：\(notices.joined(separator: "；"))")
                    .font(.system(size: 12))
                    .foregroundStyle(TSTheme.inkTertiary)
                    .lineSpacing(3)
                    .padding(.top, 6)
            }
        } else {
            // Warm, calm 1-tap empty state to generate 整理稿
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("一键整理成可直接发送的文字")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(TSTheme.inkPrimary)

                    Text("自动去除口语废话、补全标点与分段，或按你的常用风格直接重写。")
                        .font(.system(size: 14))
                        .foregroundStyle(TSTheme.inkSecondary)
                        .lineSpacing(4)
                }

                Button {
                    TSHaptics.impact(.medium)
                    if let first = quickStyleOptions.first {
                        runQuickStyle(first)
                    } else {
                        startCorrection(mode: .cleanSpeech, customPrompt: nil)
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "sparkles")
                            .font(.system(size: 14, weight: .semibold))
                        Text(isAIBusy ? "正在整理中…" : "立即 AI 整理")
                            .font(.system(size: 15, weight: .semibold))
                    }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, minHeight: 46)
                    .background(TSTheme.record, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(isAIBusy || !hasSourceText)
                .opacity((isAIBusy || !hasSourceText) ? 0.55 : 1)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(quickStyleOptions.prefix(5)) { option in
                            Button {
                                TSHaptics.impact(.light)
                                runQuickStyle(option)
                            } label: {
                                Text(option.title)
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(TSTheme.inkSecondary)
                                    .padding(.horizontal, 11)
                                    .padding(.vertical, 6)
                                    .background(TSTheme.fill, in: Capsule())
                            }
                            .buttonStyle(.plain)
                            .disabled(isAIBusy || !hasSourceText)
                        }
                    }
                }
            }
            .padding(18)
            .background(TSTheme.surface, in: RoundedRectangle(cornerRadius: TSTheme.radiusMedium, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: TSTheme.radiusMedium, style: .continuous)
                    .strokeBorder(TSTheme.separator.opacity(0.6), lineWidth: 0.5)
            )
            .padding(.top, 8)
        }
    }

    // MARK: - Tab 2: 原文 (LazyVStack + Equatable rows, tap any sentence to play)

    @ViewBuilder
    private var originalTabContent: some View {
        if !record.segments.isEmpty {
            let activeID = playback.activeSegmentID
            LazyVStack(alignment: .leading, spacing: 2) {
                ForEach(record.segments) { segment in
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
            .padding(.horizontal, -10)
        } else if !originalParagraphs.isEmpty {
            LazyVStack(alignment: .leading, spacing: 14) {
                ForEach(Array(originalParagraphs.enumerated()), id: \.offset) { _, paragraph in
                    Text(paragraph)
                        .font(.system(size: 16.5))
                        .foregroundStyle(TSTheme.inkPrimary)
                        .lineSpacing(7)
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

    // MARK: - Tab 3: 摘要与待办

    @ViewBuilder
    private var summaryTabContent: some View {
        if let summary = record.summaryText?.trimmingCharacters(in: .whitespacesAndNewlines), !summary.isEmpty {
            let sections = parseSummarySections(summary)

            VStack(alignment: .leading, spacing: 18) {
                if !sections.keyPoints.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("核心要点")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(TSTheme.inkSecondary)

                        VStack(alignment: .leading, spacing: 10) {
                            ForEach(Array(sections.keyPoints.enumerated()), id: \.offset) { _, point in
                                HStack(alignment: .top, spacing: 10) {
                                    Circle()
                                        .fill(TSTheme.record)
                                        .frame(width: 5, height: 5)
                                        .padding(.top, 9)
                                    Text(point)
                                        .font(.system(size: 16))
                                        .foregroundStyle(TSTheme.inkPrimary)
                                        .lineSpacing(6)
                                        .textSelection(.enabled)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                            }
                        }
                    }
                }

                if !sections.actionItems.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("待办清单")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(TSTheme.inkSecondary)

                        VStack(alignment: .leading, spacing: 10) {
                            ForEach(Array(sections.actionItems.enumerated()), id: \.offset) { _, item in
                                let isDone = record.completedActionItems.contains(item)
                                Button {
                                    TSHaptics.impact(.light)
                                    toggleActionItem(item)
                                } label: {
                                    HStack(alignment: .top, spacing: 10) {
                                        Image(systemName: isDone ? "checkmark.circle.fill" : "circle")
                                            .font(.system(size: 17))
                                            .foregroundStyle(isDone ? TSTheme.record : TSTheme.inkTertiary)
                                            .padding(.top, 2)
                                        Text(item)
                                            .font(.system(size: 16))
                                            .strikethrough(isDone)
                                            .foregroundStyle(isDone ? TSTheme.inkTertiary : TSTheme.inkPrimary)
                                            .lineSpacing(5)
                                            .multilineTextAlignment(.leading)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                    }
                                    .padding(.vertical, 2)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }

                if sections.keyPoints.isEmpty && sections.actionItems.isEmpty {
                    Text(summary)
                        .font(.system(size: 16))
                        .foregroundStyle(TSTheme.inkPrimary)
                        .lineSpacing(6)
                        .textSelection(.enabled)
                }

                HStack {
                    if let modelName = record.summaryModelName {
                        Text(summaryFootnote(modelName: modelName))
                            .font(.system(size: 12))
                            .foregroundStyle(TSTheme.inkTertiary)
                    }
                    Spacer()
                    Button {
                        TSHaptics.impact(.light)
                        startSummary()
                    } label: {
                        Text("重新生成")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(TSTheme.inkSecondary)
                    }
                    .buttonStyle(.plain)
                    .disabled(isAIBusy || !hasSourceText)
                }
                .padding(.top, 4)
            }
        } else {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("提炼核心要点与可执行待办")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(TSTheme.inkPrimary)

                    Text("基于本条记录在本地生成结构化摘要，待办事项可直接勾选并自动保存。")
                        .font(.system(size: 14))
                        .foregroundStyle(TSTheme.inkSecondary)
                        .lineSpacing(4)
                }

                Button {
                    TSHaptics.impact(.medium)
                    startSummary()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "text.badge.checkmark")
                            .font(.system(size: 14, weight: .semibold))
                        Text(correctionService.isSummarizing ? "正在生成摘要…" : "一键生成摘要与待办")
                            .font(.system(size: 15, weight: .semibold))
                    }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, minHeight: 46)
                    .background(TSTheme.record, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(isAIBusy || !hasSourceText)
                .opacity((isAIBusy || !hasSourceText) ? 0.55 : 1)
            }
            .padding(18)
            .background(TSTheme.surface, in: RoundedRectangle(cornerRadius: TSTheme.radiusMedium, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: TSTheme.radiusMedium, style: .continuous)
                    .strokeBorder(TSTheme.separator.opacity(0.6), lineWidth: 0.5)
            )
            .padding(.top, 8)
        }
    }

    // MARK: - In-Place正文 Editor (Replaces Heavy Multi-Field Form)

    private var inlineEditorView: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("正在编辑\(selectedTab.rawValue)")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(TSTheme.inkSecondary)

                Spacer()

                Button("取消") {
                    isEditing = false
                }
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(TSTheme.inkSecondary)

                Button("保存") {
                    commitInlineEdit()
                }
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(TSTheme.record)
                .padding(.leading, 8)
            }

            TextEditor(text: $editingDraft)
                .font(.system(size: 16.5))
                .foregroundStyle(TSTheme.inkPrimary)
                .lineSpacing(7)
                .scrollContentBackground(.hidden)
                .padding(12)
                .frame(minHeight: 360)
                .background(TSTheme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(TSTheme.separator, lineWidth: 0.6)
                )
        }
    }

    // MARK: - Summary Parsing & Action Items

    private struct ParsedSummary {
        let keyPoints: [String]
        let actionItems: [String]
    }

    private func parseSummarySections(_ summary: String) -> ParsedSummary {
        var keyPoints: [String] = []
        var actionItems: [String] = []
        var inActionSection = false

        let rawLines = summary
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }

        for line in rawLines {
            let lower = line.lowercased()
            if line.hasPrefix("#") || line.hasPrefix("**") {
                if line.contains("待办") || lower.contains("action") || lower.contains("todo") {
                    inActionSection = true
                } else if line.contains("摘要") || line.contains("要点") || lower.contains("summary") {
                    inActionSection = false
                }
                continue
            }

            let isCheckbox = line.hasPrefix("- [ ]") || line.hasPrefix("- [x]") || line.hasPrefix("- [X]") || line.hasPrefix("[ ]")
            let isBullet = isCheckbox || line.hasPrefix("- ") || line.hasPrefix("• ") || line.hasPrefix("* ")
            let cleaned = cleanSummaryBullet(line)
            guard !cleaned.isEmpty else { continue }

            if isCheckbox || (inActionSection && isBullet) {
                actionItems.append(cleaned)
            } else {
                keyPoints.append(cleaned)
            }
        }

        return ParsedSummary(keyPoints: keyPoints, actionItems: actionItems)
    }

    private func cleanSummaryBullet(_ raw: String) -> String {
        var text = raw
        for prefix in ["- [ ] ", "- [x] ", "- [X] ", "[ ] ", "- ", "• ", "* "] {
            if text.hasPrefix(prefix) {
                text = String(text.dropFirst(prefix.count))
                break
            }
        }
        return text.trimmingCharacters(in: .whitespaces)
    }

    private func toggleActionItem(_ item: String) {
        guard !isDeleted else { return }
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

    // MARK: - Actions

    private func copyCurrentTab() {
        UIPasteboard.general.string = currentTabCopyText
        flashCopied()
    }

    private func shareCurrentTab() {
        let text = currentTabCopyText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        shareItems = [text]
        showShareSheet = true
    }

    private func toggleInlineEdit() {
        if isEditing {
            commitInlineEdit()
        } else {
            switch selectedTab {
            case .polished:
                editingDraft = record.correctedText ?? record.fullText
            case .original:
                editingDraft = record.fullText
            case .summary:
                editingDraft = record.summaryText ?? ""
            }
            isEditing = true
        }
    }

    private func commitInlineEdit() {
        defer { isEditing = false }
        guard !isDeleted else { return }
        let trimmed = editingDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        switch selectedTab {
        case .polished:
            record.correctedText = trimmed.isEmpty ? nil : editingDraft
        case .original:
            record.fullText = editingDraft
        case .summary:
            record.summaryText = trimmed.isEmpty ? nil : editingDraft
        }
        record.updatedAt = Date()
        transcriptStore.saveIfPresent(record)
    }

    private func commitTitleRename() {
        guard !isDeleted else { return }
        let trimmed = titleDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        record.title = trimmed
        record.updatedAt = Date()
        transcriptStore.saveIfPresent(record)
    }

    private func deleteCurrentRecord() {
        playback.stop()
        correctionTask?.cancel()
        summaryTask?.cancel()
        diarizationTask?.cancel()
        activeRecordingSession?.cancelBackgroundCorrection(for: record.id)
        transcriptStore.delete(record)
        isDeleted = true
        dismiss()
    }

    /// P0 #5 & #6: Truly cancels both detail-local AI tasks AND RecordingSessionController background correction.
    private func skipOngoingAI() {
        skippedBackgroundCorrection = true
        correctionTask?.cancel()
        summaryTask?.cancel()
        activeRecordingSession?.cancelBackgroundCorrection(for: record.id)
    }

    private func export(format: ExportFormat) {
        let preferCorrected = record.hasCorrection
        if let url = try? TranscriptExporter.writeTemporaryFile(for: record, format: format, preferCorrected: preferCorrected) {
            shareItems = [url]
            showShareSheet = true
        }
    }

    private func flashCopied() {
        withAnimation(.easeOut(duration: 0.18)) { copiedToast = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            withAnimation(.easeIn(duration: 0.18)) { copiedToast = false }
        }
    }

    private func runQuickStyle(_ option: QuickStyleOption) {
        if option.requiresPro && !entitlementManager.isPro {
            paywallFeature = .customPrompts
            showPaywall = true
            return
        }
        switch option.kind {
        case .builtInMode(let mode):
            selectedMode = mode
            selectedCustomPromptID = nil
            startCorrection(mode: mode, customPrompt: nil)
        case .builtInPrompt(let name, let instruction):
            let prompt = CustomPrompt(name: name, instruction: instruction, isBuiltInTemplate: true)
            startCorrection(mode: .polished, customPrompt: prompt)
        case .customPrompt(let prompt):
            selectedCustomPromptID = prompt.id
            startCorrection(mode: .polished, customPrompt: prompt)
        }
    }

    private func startCorrection(mode: CorrectionMode, customPrompt: CustomPrompt?) {
        guard let llm = modelManager.activeLLMModel, let llmURL = modelManager.activeLLMModelURL else {
            showNeedModelAlert = true
            return
        }
        guard entitlementManager.hasAccess(to: .unlimitedCorrections) else {
            paywallFeature = .unlimitedCorrections
            showPaywall = true
            return
        }

        skippedBackgroundCorrection = false
        correctionTask?.cancel()
        let vocab = entitlementManager.isPro ? vocabularyStore : nil
        let targetRecordID = record.id
        correctionTask = Task {
            do {
                let correctionInput = (customPrompt != nil && !record.speakers.isEmpty) ? record.speakerTranscript : record.fullText
                let result = try await correctionService.correct(
                    text: correctionInput,
                    mode: mode,
                    model: llm,
                    modelURL: llmURL,
                    customPrompt: customPrompt,
                    vocabulary: vocab
                )
                try Task.checkCancellation()
                guard !isDeleted else { return }
                guard var latest = transcriptStore.records.first(where: { $0.id == targetRecordID }) else { return }
                entitlementManager.consumeCorrectionQuotaIfNeeded()
                latest.applyCorrection(result)
                guard transcriptStore.saveIfPresent(latest) else { return }
                if isEditing {
                    record.applyCorrection(result)
                } else {
                    record = transcriptStore.records.first(where: { $0.id == targetRecordID }) ?? latest
                }
                selectedTab = .polished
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
        let targetRecordID = record.id
        diarizationTask = Task { @MainActor in
            do {
                let result = try await SpeakerDiarizer.diarize(url: url, segments: segments)
                try Task.checkCancellation()
                guard !isDeleted else {
                    isDiarizing = false
                    return
                }
                guard var latest = transcriptStore.records.first(where: { $0.id == targetRecordID }) else {
                    isDiarizing = false
                    return
                }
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
                    record = transcriptStore.records.first(where: { $0.id == targetRecordID }) ?? latest
                }
                isDiarizing = false
                selectedTab = .original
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

        skippedBackgroundCorrection = false
        summaryTask?.cancel()
        let sourceText = record.summaryInput
        let targetRecordID = record.id
        summaryTask = Task {
            do {
                let result = try await correctionService.summarize(
                    text: sourceText,
                    model: llm,
                    modelURL: llmURL
                )
                try Task.checkCancellation()
                guard !isDeleted else { return }
                guard var latest = transcriptStore.records.first(where: { $0.id == targetRecordID }) else { return }
                entitlementManager.consumeCorrectionQuotaIfNeeded()
                latest.applySummary(result)
                guard transcriptStore.saveIfPresent(latest) else { return }
                if isEditing {
                    record.applySummary(result)
                } else {
                    record = transcriptStore.records.first(where: { $0.id == targetRecordID }) ?? latest
                }
                selectedTab = .summary
            } catch is CancellationError {
                return
            } catch {
                correctionError = error.localizedDescription
            }
        }
    }
}

// MARK: - 1-Tap Style Picker Sheet (「换风格」)

private struct StylePickerSheet: View {
    let options: [TranscriptDetailView.QuickStyleOption]
    let currentStyleLabel: String?
    let isPro: Bool
    let remainingFreeCorrections: Int
    let dailyFreeLimit: Int
    let isBusy: Bool
    let hasText: Bool
    let onSelectOption: (TranscriptDetailView.QuickStyleOption) -> Void
    let onOpenCustomPrompts: () -> Void
    let onRequestPro: (ProFeature) -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(options) { option in
                        let locked = option.requiresPro && !isPro
                        let isCurrent = currentStyleLabel == option.title
                        Button {
                            TSHaptics.impact(.light)
                            if locked {
                                onRequestPro(.customPrompts)
                            } else {
                                onSelectOption(option)
                            }
                        } label: {
                            HStack(spacing: 12) {
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(spacing: 6) {
                                        Text(option.title)
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(TSTheme.inkPrimary)
                                        if locked {
                                            Text("Pro")
                                                .font(.caption2.weight(.semibold))
                                                .foregroundStyle(TSTheme.record)
                                        }
                                    }
                                    Text(option.subtitle)
                                        .font(.caption)
                                        .foregroundStyle(TSTheme.inkSecondary)
                                        .lineLimit(2)
                                }

                                Spacer()

                                if isCurrent {
                                    Image(systemName: "checkmark")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(TSTheme.record)
                                } else {
                                    Image(systemName: locked ? "lock" : "wand.and.stars")
                                        .font(.caption)
                                        .foregroundStyle(TSTheme.inkTertiary)
                                }
                            }
                            .padding(.vertical, 2)
                        }
                        .buttonStyle(.plain)
                        .disabled(isBusy || !hasText)
                    }
                } header: {
                    Text("轻点即刻按风格整理")
                } footer: {
                    if !isPro {
                        Text("免费版今日剩余 \(remainingFreeCorrections)/\(dailyFreeLimit) 次本地 AI 整理。")
                    }
                }

                Section {
                    Button {
                        onOpenCustomPrompts()
                    } label: {
                        Label("管理自定义提示词与词库", systemImage: "slider.horizontal.3")
                            .foregroundStyle(TSTheme.inkPrimary)
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("换风格")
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
                VStack(alignment: .leading, spacing: 24) {
                    if !correctedParagraphs.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text("整理稿 · \(record.correctionStyleLabel ?? "已整理")")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(TSTheme.record)
                                Spacer()
                                Button("复制") {
                                    onCopy(record.correctedText ?? "")
                                }
                                .font(.caption.weight(.medium))
                                .foregroundStyle(TSTheme.inkSecondary)
                            }

                            LazyVStack(alignment: .leading, spacing: 12) {
                                ForEach(Array(correctedParagraphs.enumerated()), id: \.offset) { _, paragraph in
                                    Text(paragraph)
                                        .font(.system(size: 16))
                                        .foregroundStyle(TSTheme.inkPrimary)
                                        .lineSpacing(6)
                                        .textSelection(.enabled)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                            }

                            if let modelName = record.correctionModelName {
                                Text(correctionFootnote(modelName: modelName))
                                    .font(.caption)
                                    .foregroundStyle(TSTheme.inkTertiary)
                            }
                        }

                        Divider()
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("原始转写")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(TSTheme.inkSecondary)
                            Spacer()
                            Button("复制") {
                                onCopy(record.fullText)
                            }
                            .font(.caption.weight(.medium))
                            .foregroundStyle(TSTheme.inkSecondary)
                        }

                        LazyVStack(alignment: .leading, spacing: 12) {
                            ForEach(Array(originalParagraphs.enumerated()), id: \.offset) { _, paragraph in
                                Text(paragraph)
                                    .font(.system(size: 15.5))
                                    .foregroundStyle(TSTheme.inkSecondary)
                                    .lineSpacing(6)
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }
                }
                .padding(TSTheme.pageMargin)
            }
            .background(TSTheme.readingCanvas.ignoresSafeArea())
            .navigationTitle("对比原文")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }

    private func correctionFootnote(modelName: String) -> String {
        if let sec = record.correctionLatencySeconds {
            return "由 \(modelName) 本地整理 · \(String(format: "%.1fs", sec))"
        }
        return "由 \(modelName) 本地整理"
    }
}

// MARK: - Detail Organization Sheet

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
                    if let error = transcriptStore.organizationError {
                        Text(error).font(.caption).foregroundStyle(TSTheme.destructive)
                    }
                }

                Section {
                    HStack {
                        TextField("输入标签，用逗号分隔", text: $newTags)
                            .onSubmit { appendTypedTags() }
                        Button("添加") { appendTypedTags() }
                            .disabled(TranscriptOrganization.parseTags(newTags).isEmpty)
                    }
                    ForEach(tags, id: \.self) { tag in
                        HStack {
                            Label(tag, systemImage: "tag")
                            Spacer()
                            Button(role: .destructive) {
                                tags.removeAll { $0 == tag }
                            } label: {
                                Image(systemName: "minus.circle")
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("删除标签 \(tag)")
                        }
                    }
                } header: {
                    Text("标签")
                } footer: {
                    Text("可一次输入多个标签，例如：会议，产品，重要")
                }

                let suggestions = transcriptStore.allTags.filter { existing in
                    !tags.contains { $0.localizedCaseInsensitiveCompare(existing) == .orderedSame }
                }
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

// MARK: - Export Format Sheet (Low-Frequency Multi-Format File Export)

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
                                                .foregroundStyle(TSTheme.record)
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
            .navigationTitle("导出文件")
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
