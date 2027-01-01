import SwiftUI

/// 单主屏「声记」：顶部大标题 + 原生下拉搜索 + 右上角直达设置齿轮；
/// 无模型时首页顶部一键准备；按日期分组的暖白卡片；底部正中 64pt 朱红录音键 + 左侧一步导入。
struct LibraryView: View {
    let transcriptStore: TranscriptStore
    @Bindable var modelManager: ModelManager
    let correctionService: TranscriptCorrectionService
    let vocabularyStore: CustomVocabularyStore
    let promptStore: CustomPromptStore
    let entitlementManager: EntitlementManager
    @Bindable var recordingSession: RecordingSessionController
    @Bindable var importSession: ImportSessionController
    @Binding var path: [UUID]
    let openDirectImport: () -> Void
    let openImportSheet: () -> Void
    let openSettings: () -> Void

    @State private var searchText = ""
    @State private var folderFilter: TranscriptFolderFilter = .all
    @State private var selectedTag: String?
    @State private var showFolders = false
    @State private var showNewFolder = false
    @State private var newFolderName = ""
    @State private var pendingMoveIDs: Set<UUID> = []
    @State private var pendingDeleteRecord: TranscriptRecord?
    @State private var archivingRecord: TranscriptRecord?
    @State private var scrollToTopSerial = 0

    private enum DateBucket: String, CaseIterable, Identifiable {
        case pinned = "置顶"
        case today = "今天"
        case yesterday = "昨天"
        case thisWeek = "本周"
        case earlier = "更早"

        var id: String { rawValue }
    }

    private struct RecordSection: Identifiable {
        let bucket: DateBucket
        let records: [TranscriptRecord]
        var id: String { bucket.id }
    }

    private var items: [TranscriptRecord] {
        transcriptStore.filtered(query: searchText, folder: folderFilter, tag: selectedTag)
    }

    private var groupedSections: [RecordSection] {
        let calendar = Calendar.current
        let now = Date()
        let startOfToday = calendar.startOfDay(for: now)
        let weekCutoff = calendar.date(byAdding: .day, value: -6, to: startOfToday) ?? startOfToday

        var buckets: [DateBucket: [TranscriptRecord]] = [:]
        for record in items {
            let bucket: DateBucket
            if record.isPinned {
                bucket = .pinned
            } else if calendar.isDateInToday(record.createdAt) {
                bucket = .today
            } else if calendar.isDateInYesterday(record.createdAt) {
                bucket = .yesterday
            } else if record.createdAt >= weekCutoff {
                bucket = .thisWeek
            } else {
                bucket = .earlier
            }
            buckets[bucket, default: []].append(record)
        }

        return DateBucket.allCases.compactMap { bucket in
            guard let list = buckets[bucket], !list.isEmpty else { return nil }
            return RecordSection(bucket: bucket, records: list)
        }
    }

    private var isFiltered: Bool {
        !searchText.isEmpty || folderFilter != .all || selectedTag != nil
    }

    private var missingCoreModel: Bool {
        modelManager.installedLanguages.isEmpty || !modelManager.hasVAD
    }

    private func count(for filter: TranscriptFolderFilter) -> Int {
        transcriptStore.filtered(query: "", folder: filter, tag: nil).count
    }

    private var folderTitle: String {
        switch folderFilter {
        case .all: return "全部"
        case .unfiled: return "未归档"
        case .folder(let id): return transcriptStore.folder(id: id)?.name ?? "全部"
        }
    }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollViewReader { proxy in
                List {
                    topAnchor

                    if missingCoreModel {
                        OneClickModelSetupCard(
                            modelManager: modelManager,
                            openSettings: openSettings
                        )
                        .plainRow(top: 6, bottom: 10)
                    }

                    if let tag = selectedTag {
                        activeTagChip(tag)
                            .plainRow(top: 4, bottom: 6)
                    }

                    if items.isEmpty {
                        emptyState
                            .plainRow(top: 12, bottom: 12)
                    } else {
                        ForEach(groupedSections) { section in
                            Section {
                                ForEach(section.records) { record in
                                    recordRow(record)
                                        .plainRow(top: 5, bottom: 5)
                                }
                            } header: {
                                sectionHeader(section.bucket.rawValue)
                            }
                        }
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .background(TSTheme.canvas.ignoresSafeArea())
                .environment(\.defaultMinListRowHeight, 0)
                .onChange(of: importSession.finishSerial) { _, _ in
                    scrollToTopSerial += 1
                }
                .onChange(of: scrollToTopSerial) { _, _ in
                    withAnimation { proxy.scrollTo("library-top", anchor: .top) }
                }
            }
            .navigationTitle("声记")
            .navigationBarTitleDisplayMode(.large)
            .searchable(text: $searchText, prompt: "搜索记录、摘要或标签")
            .toolbar { navigationToolbar }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                bottomArea
            }
            .navigationDestination(for: UUID.self) { id in
                if let record = transcriptStore.records.first(where: { $0.id == id }) {
                    TranscriptDetailView(
                        record: record,
                        transcriptStore: transcriptStore,
                        modelManager: modelManager,
                        correctionService: correctionService,
                        vocabularyStore: vocabularyStore,
                        promptStore: promptStore,
                        entitlementManager: entitlementManager,
                        openModelsTab: openSettings,
                        recordingSession: recordingSession
                    )
                } else {
                    Text("这条记录已被删除")
                        .foregroundStyle(TSTheme.inkSecondary)
                }
            }
            .sheet(isPresented: $showFolders) {
                FolderManagementView(transcriptStore: transcriptStore)
            }
            .confirmationDialog(
                "删除这条记录？",
                isPresented: Binding(
                    get: { pendingDeleteRecord != nil },
                    set: { if !$0 { pendingDeleteRecord = nil } }
                ),
                titleVisibility: .visible
            ) {
                Button("删除", role: .destructive) {
                    if let record = pendingDeleteRecord {
                        recordingSession.cancelBackgroundCorrection(for: record.id)
                        transcriptStore.delete(record)
                    }
                    pendingDeleteRecord = nil
                }
                Button("取消", role: .cancel) {
                    pendingDeleteRecord = nil
                }
            } message: {
                Text("删除后音频与转写文字将无法恢复。")
            }
            .confirmationDialog(
                "归档到文件夹",
                isPresented: Binding(
                    get: { archivingRecord != nil },
                    set: { if !$0 { archivingRecord = nil } }
                ),
                titleVisibility: .visible
            ) {
                if let target = archivingRecord {
                    Button("未归档") {
                        transcriptStore.moveRecords(ids: [target.id], to: nil)
                        archivingRecord = nil
                    }
                    ForEach(transcriptStore.folders) { folder in
                        Button(folder.name) {
                            transcriptStore.moveRecords(ids: [target.id], to: folder.id)
                            archivingRecord = nil
                        }
                    }
                    Button("新建文件夹并移入…") {
                        pendingMoveIDs = [target.id]
                        archivingRecord = nil
                        showNewFolder = true
                    }
                }
                Button("取消", role: .cancel) {
                    archivingRecord = nil
                }
            }
            .alert("新建文件夹", isPresented: $showNewFolder) {
                TextField("文件夹名称", text: $newFolderName)
                Button("取消", role: .cancel) {
                    newFolderName = ""
                    pendingMoveIDs = []
                }
                Button("创建") {
                    if let folder = transcriptStore.createFolder(name: newFolderName) {
                        if !pendingMoveIDs.isEmpty {
                            transcriptStore.moveRecords(ids: pendingMoveIDs, to: folder.id)
                        }
                    }
                    newFolderName = ""
                    pendingMoveIDs = []
                }
            }
            .alert("提示", isPresented: Binding(
                get: { transcriptStore.organizationError != nil && !showFolders },
                set: { if !$0 { transcriptStore.organizationError = nil } }
            )) {
                Button("确定", role: .cancel) {}
            } message: {
                Text(transcriptStore.organizationError ?? "")
            }
            .onChange(of: transcriptStore.folders) { _, folders in
                if case .folder(let id) = folderFilter, !folders.contains(where: { $0.id == id }) {
                    folderFilter = .all
                }
            }
        }
    }

    private var topAnchor: some View {
        Color.clear
            .frame(height: 0)
            .id("library-top")
            .plainRow(top: 0, bottom: 0)
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.footnote.weight(.semibold))
            .foregroundStyle(TSTheme.inkSecondary)
            .textCase(nil)
            .padding(.horizontal, 4)
            .padding(.top, 8)
            .padding(.bottom, 2)
    }

    // MARK: - Navigation Bar

    @ToolbarContentBuilder
    private var navigationToolbar: some ToolbarContent {
        if !transcriptStore.folders.isEmpty || folderFilter != .all {
            ToolbarItem(placement: .topBarLeading) {
                folderMenu
            }
        }

        ToolbarItem(placement: .topBarTrailing) {
            Button {
                TSHaptics.impact(.light)
                openSettings()
            } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 17, weight: .regular))
                    .foregroundStyle(TSTheme.inkPrimary)
            }
            .accessibilityLabel("设置")
        }
    }

    private var folderMenu: some View {
        Menu {
            Picker("文件夹", selection: $folderFilter) {
                Text("全部记录（\(transcriptStore.records.count)）").tag(TranscriptFolderFilter.all)
                Text("未归档（\(count(for: .unfiled))）").tag(TranscriptFolderFilter.unfiled)
                ForEach(transcriptStore.folders) { folder in
                    Text("\(folder.name)（\(count(for: .folder(folder.id)))）").tag(TranscriptFolderFilter.folder(folder.id))
                }
            }
            Divider()
            Button {
                pendingMoveIDs = []
                showNewFolder = true
            } label: {
                Label("新建文件夹…", systemImage: "folder.badge.plus")
            }
            Button {
                showFolders = true
            } label: {
                Label("管理文件夹…", systemImage: "folder")
            }
        } label: {
            HStack(spacing: 3) {
                Text(folderTitle)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.system(size: 10, weight: .semibold))
            }
            .foregroundStyle(TSTheme.inkSecondary)
        }
        .accessibilityLabel("文件夹：\(folderTitle)")
    }

    private func activeTagChip(_ tag: String) -> some View {
        HStack {
            HStack(spacing: 6) {
                Text("#\(tag)")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(TSTheme.inkPrimary)
                Button {
                    selectedTag = nil
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.footnote)
                        .foregroundStyle(TSTheme.inkTertiary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清除标签筛选")
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(TSTheme.surface, in: Capsule())
            .overlay(Capsule().strokeBorder(TSTheme.separator.opacity(0.65), lineWidth: 0.5))
            Spacer()
        }
    }

    // MARK: - Rows

    @ViewBuilder
    private func recordRow(_ record: TranscriptRecord) -> some View {
        Button {
            path.append(record.id)
        } label: {
            TranscriptNoteCard(
                record: record,
                folderName: transcriptStore.folder(id: record.folderID)?.name,
                isOrganizing: recordingSession.isBackgroundCorrecting(record.id)
            )
        }
        .buttonStyle(.plain)
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button(role: .destructive) {
                TSHaptics.impact(.light)
                pendingDeleteRecord = record
            } label: {
                Label("删除", systemImage: "trash")
            }

            Button {
                TSHaptics.impact(.light)
                archivingRecord = record
            } label: {
                Label("归档", systemImage: "folder")
            }
            .tint(TSTheme.accent)

            Button {
                TSHaptics.impact(.light)
                transcriptStore.togglePin(record)
            } label: {
                Label(record.isPinned ? "取消置顶" : "置顶", systemImage: record.isPinned ? "pin.slash" : "pin")
            }
            .tint(TSTheme.inkSecondary)
        }
        .contextMenu {
            Button {
                transcriptStore.togglePin(record)
            } label: {
                Label(record.isPinned ? "取消置顶" : "置顶", systemImage: record.isPinned ? "pin.slash" : "pin")
            }

            Button {
                archivingRecord = record
            } label: {
                Label("归档到文件夹…", systemImage: "folder")
            }

            if !record.tags.isEmpty {
                Menu {
                    ForEach(record.tags, id: \.self) { tag in
                        Button {
                            selectedTag = tag
                        } label: {
                            Label("#\(tag)", systemImage: "tag")
                        }
                    }
                } label: {
                    Label("按标签筛选", systemImage: "tag")
                }
            }

            Divider()

            Button(role: .destructive) {
                pendingDeleteRecord = record
            } label: {
                Label("删除记录", systemImage: "trash")
            }
        }
    }

    // MARK: - Empty State

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: isFiltered ? "magnifyingglass" : "waveform")
                .font(.system(size: 30, weight: .light))
                .foregroundStyle(TSTheme.inkTertiary)
                .padding(.bottom, 4)

            Text(isFiltered ? "没有匹配的记录" : "点下方红键，想到什么直接说")
                .font(.headline.weight(.medium))
                .foregroundStyle(TSTheme.inkPrimary)
                .multilineTextAlignment(.center)

            Text(isFiltered ? "换个关键词，或清除筛选条件。" : "纯本地转写，断网也能用")
                .font(.subheadline)
                .foregroundStyle(TSTheme.inkSecondary)
                .multilineTextAlignment(.center)

            if isFiltered {
                Button("清除筛选") {
                    searchText = ""
                    folderFilter = .all
                    selectedTag = nil
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(TSTheme.record)
                .padding(.top, 6)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, missingCoreModel ? 44 : 96)
    }

    // MARK: - Bottom Bar

    private var bottomArea: some View {
        VStack(spacing: 0) {
            ActivityStatusStrip(
                recordingSession: recordingSession,
                importSession: importSession,
                openImportSheet: openImportSheet
            )

            Divider()
                .overlay(TSTheme.separator.opacity(0.6))

            homeBar
                .padding(.horizontal, 20)
                .padding(.top, 10)
                .padding(.bottom, 8)
        }
        .background(.ultraThinMaterial)
    }

    private var homeBar: some View {
        ZStack {
            HStack {
                importButton
                Spacer()
            }

            recordButton
        }
        .frame(height: 68)
    }

    /// 左侧一步直达导入按钮：点一次直接弹出系统文件选择器；长按可打开导入选项。
    private var importButton: some View {
        Button {
            TSHaptics.impact(.light)
            openDirectImport()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "square.and.arrow.down")
                    .font(.system(size: 14, weight: .semibold))
                Text("导入")
                    .font(.subheadline.weight(.medium))
            }
            .foregroundStyle(TSTheme.inkPrimary)
            .padding(.horizontal, 14)
            .frame(height: 40)
            .background(TSTheme.surface, in: Capsule())
            .overlay(
                Capsule()
                    .strokeBorder(TSTheme.separator.opacity(0.75), lineWidth: 0.5)
            )
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button {
                openDirectImport()
            } label: {
                Label("选择文件导入", systemImage: "doc.badge.plus")
            }
            Button {
                openImportSheet()
            } label: {
                Label("导入选项与队列…", systemImage: "slider.horizontal.3")
            }
        }
        .accessibilityLabel("导入音视频")
    }

    /// 正中经典 64pt 外环 + 48pt 朱红实心圆录音键：点一次立即开始录音。
    private var recordButton: some View {
        Button {
            TSHaptics.impact(.medium)
            recordingSession.startOrExpand()
        } label: {
            ZStack {
                Circle()
                    .strokeBorder(TSTheme.record.opacity(0.32), lineWidth: 2.5)
                    .frame(width: 64, height: 64)

                if recordingSession.isActive {
                    Circle()
                        .fill(TSTheme.record.opacity(0.14))
                        .frame(width: 52, height: 52)
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(TSTheme.record)
                        .frame(width: 20, height: 20)
                } else {
                    Circle()
                        .fill(TSTheme.record)
                        .frame(width: 48, height: 48)
                        .shadow(color: TSTheme.record.opacity(0.28), radius: 10, x: 0, y: 4)
                }
            }
            .frame(width: 64, height: 64)
            .contentShape(Circle())
        }
        .buttonStyle(HomeRecordPressStyle())
        .accessibilityLabel(recordingSession.isActive ? "回到录音" : "开始录音")
    }
}

private struct HomeRecordPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.92 : 1.0)
            .animation(.spring(response: 0.22, dampingFraction: 0.72), value: configuration.isPressed)
    }
}

// MARK: - 首页无模型一键准备卡片

private struct OneClickModelSetupCard: View {
    @Bindable var modelManager: ModelManager
    let openSettings: () -> Void

    @Environment(\.colorScheme) private var scheme

    private var defaultSpec: ASRModelSpec {
        ModelCatalog.allModels.first(where: { $0.id == "zh" }) ?? ModelCatalog.allModels[0]
    }

    private var downloadState: ModelDownloadState {
        modelManager.downloadStates[defaultSpec.id] ?? .idle
    }

    private var approxTotalMB: Int {
        Int((defaultSpec.approxSizeMB + ModelCatalog.sileroVAD.approxSizeMB + ModelCatalog.tinyPar.approxSizeMB).rounded())
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                ZStack {
                    Circle()
                        .fill(TSTheme.record.opacity(0.12))
                        .frame(width: 40, height: 40)
                    Image(systemName: "waveform.badge.mic")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(TSTheme.record)
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text("一键准备中文离线语音")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(TSTheme.inkPrimary)
                    Text("约 \(approxTotalMB) MB · 纯离线不上传，下完即可立刻开录")
                        .font(.footnote)
                        .foregroundStyle(TSTheme.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }

            switch downloadState {
            case .idle:
                HStack(spacing: 12) {
                    Button {
                        TSHaptics.impact(.medium)
                        modelManager.downloadModel(defaultSpec)
                    } label: {
                        Text("立即准备")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 18)
                            .frame(height: 36)
                            .background(TSTheme.record, in: Capsule())
                    }
                    .buttonStyle(.plain)

                    Button {
                        openSettings()
                    } label: {
                        Text("其他语种")
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(TSTheme.inkSecondary)
                    }
                    .buttonStyle(.plain)

                    Spacer()
                }

            case .downloading(let progress):
                VStack(alignment: .leading, spacing: 6) {
                    ProgressView(value: min(1, max(0, progress)))
                        .tint(TSTheme.record)
                    HStack {
                        Text("正在下载中文离线语音… \(Int((progress * 100).rounded()))%")
                            .font(.caption.weight(.medium).monospacedDigit())
                            .foregroundStyle(TSTheme.inkSecondary)
                        Spacer()
                        Button("取消") {
                            modelManager.cancelDownload(id: defaultSpec.id)
                        }
                        .font(.caption.weight(.medium))
                        .foregroundStyle(TSTheme.inkTertiary)
                        .buttonStyle(.plain)
                    }
                }

            case .decompressing:
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                        .tint(TSTheme.record)
                    Text("正在配置离线语音包，马上就好…")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(TSTheme.inkSecondary)
                }

            case .failed(let message):
                VStack(alignment: .leading, spacing: 8) {
                    Text("下载失败：\(message)")
                        .font(.caption)
                        .foregroundStyle(TSTheme.destructive)
                        .lineLimit(2)
                    HStack(spacing: 12) {
                        Button {
                            TSHaptics.impact(.medium)
                            modelManager.downloadModel(defaultSpec)
                        } label: {
                            Text("重试")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 16)
                                .frame(height: 32)
                                .background(TSTheme.record, in: Capsule())
                        }
                        .buttonStyle(.plain)

                        Button("去设置查看") {
                            openSettings()
                        }
                        .font(.footnote)
                        .foregroundStyle(TSTheme.inkSecondary)
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(16)
        .background(TSTheme.surface, in: RoundedRectangle(cornerRadius: TSTheme.radiusMedium, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: TSTheme.radiusMedium, style: .continuous)
                .strokeBorder(TSTheme.separator.opacity(scheme == .dark ? 0.8 : 0.65), lineWidth: 0.5)
        )
        .shadow(
            color: scheme == .dark ? .clear : Color.black.opacity(0.045),
            radius: 8,
            x: 0,
            y: 2
        )
    }
}

// MARK: - 录音中 / 导入中 状态条

/// 独立子视图：只读取时长与进度，避免每秒刷新整个列表。
private struct ActivityStatusStrip: View {
    @Bindable var recordingSession: RecordingSessionController
    @Bindable var importSession: ImportSessionController
    let openImportSheet: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            if recordingSession.isMinimized {
                HStack(spacing: 10) {
                    Button {
                        recordingSession.isStagePresented = true
                    } label: {
                        HStack(spacing: 10) {
                            PulsingStatusDot(
                                color: recordingSession.isCapturingAudio ? TSTheme.record : TSTheme.inkTertiary,
                                active: recordingSession.isCapturingAudio
                            )
                            Text(recordingSession.isFinishing ? "正在保存…" : (recordingSession.isPreparing ? "正在准备…" : (recordingSession.isUserPaused ? "录音已暂停" : "录音中")))
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(TSTheme.inkPrimary)
                            Text(recordingSession.formattedElapsed)
                                .font(.subheadline.monospacedDigit())
                                .foregroundStyle(TSTheme.inkSecondary)
                            Spacer(minLength: 8)
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("回到录音，\(recordingSession.formattedElapsed)")

                    if recordingSession.isRecording {
                        Button {
                            recordingSession.togglePause()
                        } label: {
                            Image(systemName: recordingSession.isUserPaused ? "play.fill" : "pause.fill")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(TSTheme.inkPrimary)
                                .frame(width: 36, height: 36)
                                .background(TSTheme.fill, in: Circle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(recordingSession.isUserPaused ? "继续录音" : "暂停录音")

                        Button {
                            Task { await recordingSession.stopAndSave() }
                        } label: {
                            Image(systemName: "checkmark")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 36, height: 36)
                                .background(TSTheme.record, in: Circle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("完成并保存")
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 6)
            }

            if importSession.isProcessing && !importSession.isSheetPresented {
                Button {
                    openImportSheet()
                } label: {
                    HStack(spacing: 10) {
                        ProgressView()
                            .controlSize(.small)
                            .tint(TSTheme.record)
                        Text(importSession.progressLabel)
                            .font(.subheadline.weight(.medium).monospacedDigit())
                            .foregroundStyle(TSTheme.inkPrimary)
                        Text(importSession.statusText)
                            .font(.footnote)
                            .foregroundStyle(TSTheme.inkSecondary)
                            .lineLimit(1)
                        Spacer()
                        Image(systemName: "chevron.up")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(TSTheme.inkTertiary)
                    }
                    .padding(.horizontal, 20)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("查看导入进度")
            }
        }
    }
}

private struct PulsingStatusDot: View {
    let color: Color
    let active: Bool
    @State private var pulse = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            if active && !reduceMotion {
                Circle()
                    .fill(color.opacity(0.28))
                    .frame(width: 14, height: 14)
                    .scaleEffect(pulse ? 1.15 : 0.75)
                    .opacity(pulse ? 0.25 : 0.75)
                    .animation(.easeInOut(duration: 1.0).repeatForever(autoreverses: true), value: pulse)
            }
            Circle()
                .fill(color)
                .frame(width: 7, height: 7)
        }
        .frame(width: 14, height: 14)
        .onAppear { pulse = true }
    }
}

private extension View {
    /// 列表行：隐藏分隔线、透明背景、统一左右 20pt 边距。
    func plainRow(top: CGFloat = 5, bottom: CGFloat = 5) -> some View {
        self
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: top, leading: 20, bottom: bottom, trailing: 20))
    }
}

// MARK: - 暖白精致记录卡片（去重标题 / 两行预览 / 右上角时长 / 整理中脉冲状态）

private struct TranscriptNoteCard: View {
    let record: TranscriptRecord
    let folderName: String?
    let isOrganizing: Bool

    @Environment(\.colorScheme) private var scheme

    private static let previewPrefixLength = 240

    private static func previewPrefix(_ text: String) -> String {
        String(text.prefix(previewPrefixLength))
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func hasVisibleText(_ text: String?) -> Bool {
        guard let text else { return false }
        let head = text.prefix(previewPrefixLength)
        if head.contains(where: { !$0.isWhitespace }) { return true }
        return head.count == text.count ? false : !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// 优先展示润色稿，其次原文；与标题完全去重。
    private var previewText: String {
        if let corrected = record.correctedText, Self.hasVisibleText(corrected) {
            return Self.previewPrefix(corrected)
        }
        return Self.previewPrefix(record.fullText)
    }

    /// 标题绝不再机械截取正文前 24 字：
    /// 1. 若用户起过独立标题（非机械前缀且非旧自动时间戳），优先使用；
    /// 2. 否则若有 AI 摘要，取摘要首句；
    /// 3. 否则使用简洁的时间语义标题（如「今天 14:25 的录音」）。
    private var displayTitle: String {
        let rawTitle = record.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !rawTitle.isEmpty && !Self.isMechanicalTitle(rawTitle, fullText: record.fullText, correctedText: record.correctedText) {
            return rawTitle
        }
        if let summary = record.summaryText, let headline = Self.summaryHeadline(from: summary) {
            return headline
        }
        return Self.semanticTimeTitle(for: record)
    }

    private static func isMechanicalTitle(_ title: String, fullText: String, correctedText: String?) -> Bool {
        // 旧版自动时间格式如 "录音 01-01 14:25"
        if title.hasPrefix("录音 ") && title.count <= 16 {
            return true
        }
        let normTitle = normalizeForComparison(title)
        guard !normTitle.isEmpty else { return true }

        let normFull = normalizeForComparison(String(fullText.prefix(80)))
        if !normFull.isEmpty && normFull.hasPrefix(normTitle) {
            return true
        }
        if let corrected = correctedText {
            let normCorrected = normalizeForComparison(String(corrected.prefix(80)))
            if !normCorrected.isEmpty && normCorrected.hasPrefix(normTitle) {
                return true
            }
        }
        return false
    }

    private static func normalizeForComparison(_ s: String) -> String {
        s.replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func summaryHeadline(from summary: String) -> String? {
        let lines = summary
            .components(separatedBy: .newlines)
            .map { line in
                line.trimmingCharacters(in: .whitespacesAndNewlines)
                    .trimmingCharacters(in: CharacterSet(charactersIn: "#-*•·—– "))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            }
            .filter { !$0.isEmpty && $0 != "摘要" && $0 != "总结" && $0 != "核心要点" && $0 != "待办事项" }

        guard let first = lines.first else { return nil }
        let separators = CharacterSet(charactersIn: "。！？!?；;")
        let clause = first.components(separatedBy: separators).first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? first
        let candidate = clause.isEmpty ? first : clause
        if candidate.count > 28 {
            return String(candidate.prefix(28)) + "…"
        }
        return candidate
    }

    private static func semanticTimeTitle(for record: TranscriptRecord) -> String {
        let noun = record.sourceType == .importedFile ? "导入音频" : "录音"
        let calendar = Calendar.current
        let date = record.createdAt
        let time = date.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
        if calendar.isDateInToday(date) {
            return "今天 \(time) 的\(noun)"
        }
        if calendar.isDateInYesterday(date) {
            return "昨天 \(time) 的\(noun)"
        }
        if calendar.isDate(date, equalTo: Date(), toGranularity: .year) {
            let day = date.formatted(.dateTime.month().day())
            return "\(day) \(time) 的\(noun)"
        }
        let full = date.formatted(.dateTime.year().month().day())
        return "\(full) 的\(noun)"
    }

    private var footerMeta: String? {
        var parts: [String] = []
        if let folderName, !folderName.isEmpty {
            parts.append(folderName)
        }
        if let tag = record.tags.first, !tag.isEmpty {
            parts.append("#\(tag)")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                HStack(spacing: 5) {
                    if record.isPinned {
                        Image(systemName: "pin.fill")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(TSTheme.record)
                            .accessibilityLabel("已置顶")
                    }
                    Text(displayTitle)
                        .font(.system(.body, weight: .semibold))
                        .foregroundStyle(TSTheme.inkPrimary)
                        .lineLimit(1)
                }

                Spacer(minLength: 8)

                Text(TranscriptExporter.formatClock(record.duration))
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(TSTheme.inkTertiary)
            }

            let preview = previewText
            if !preview.isEmpty {
                Text(preview)
                    .font(.subheadline)
                    .foregroundStyle(TSTheme.inkSecondary)
                    .lineSpacing(3.5)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
            }

            if isOrganizing || footerMeta != nil {
                HStack(spacing: 8) {
                    if isOrganizing {
                        HStack(spacing: 4) {
                            PulsingStatusDot(color: TSTheme.record, active: true)
                            Text("整理中")
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(TSTheme.record)
                        }
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(TSTheme.record.opacity(0.08), in: Capsule())
                    }

                    if let meta = footerMeta {
                        Text(meta)
                            .font(.caption)
                            .foregroundStyle(TSTheme.inkTertiary)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 0)
                }
                .padding(.top, 2)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(TSTheme.surface, in: RoundedRectangle(cornerRadius: TSTheme.radiusMedium, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: TSTheme.radiusMedium, style: .continuous)
                .strokeBorder(TSTheme.separator.opacity(scheme == .dark ? 0.8 : 0.65), lineWidth: 0.5)
        )
        .shadow(
            color: scheme == .dark ? .clear : Color.black.opacity(0.035),
            radius: 6,
            x: 0,
            y: 2
        )
        .contentShape(RoundedRectangle(cornerRadius: TSTheme.radiusMedium, style: .continuous))
    }
}

// MARK: - 文件夹管理

private struct FolderManagementView: View {
    let transcriptStore: TranscriptStore
    @Environment(\.dismiss) private var dismiss
    @State private var newName = ""
    @State private var renaming: TranscriptFolder?
    @State private var renameText = ""
    @State private var deleting: TranscriptFolder?

    var body: some View {
        NavigationStack {
            List {
                Section("新建文件夹") {
                    HStack(spacing: 10) {
                        TextField("例如：会议、灵感、采访", text: $newName)
                        Button("添加") {
                            if transcriptStore.createFolder(name: newName) != nil {
                                newName = ""
                            }
                        }
                        .disabled(newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }

                Section("已有文件夹") {
                    if transcriptStore.folders.isEmpty {
                        Text("还没有文件夹。创建后可将记录归类。")
                            .foregroundStyle(TSTheme.inkTertiary)
                    } else {
                        ForEach(transcriptStore.folders) { folder in
                            let itemCount = transcriptStore.records.filter { $0.folderID == folder.id }.count
                            HStack {
                                Label(folder.name, systemImage: "folder")
                                    .foregroundStyle(TSTheme.inkPrimary)
                                Spacer()
                                Text("\(itemCount) 条")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(TSTheme.inkTertiary)
                            }
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                Button(role: .destructive) {
                                    deleting = folder
                                } label: {
                                    Label("删除", systemImage: "trash")
                                }
                                Button {
                                    renaming = folder
                                    renameText = folder.name
                                } label: {
                                    Label("重命名", systemImage: "pencil")
                                }
                                .tint(TSTheme.inkSecondary)
                            }
                        }
                    }
                }

                if let error = transcriptStore.organizationError {
                    Section {
                        Text(error)
                            .font(.footnote)
                            .foregroundStyle(TSTheme.destructive)
                    }
                }
            }
            .navigationTitle("文件夹")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .alert("重命名文件夹", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
                TextField("文件夹名称", text: $renameText)
                Button("取消", role: .cancel) { renaming = nil }
                Button("保存") {
                    if let folder = renaming {
                        transcriptStore.renameFolder(id: folder.id, to: renameText)
                    }
                    renaming = nil
                }
            }
            .confirmationDialog(
                "删除文件夹「\(deleting?.name ?? "")」？",
                isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                titleVisibility: .visible
            ) {
                Button("删除文件夹（保留记录）", role: .destructive) {
                    if let folder = deleting {
                        transcriptStore.deleteFolder(id: folder.id)
                    }
                    deleting = nil
                }
                Button("取消", role: .cancel) { deleting = nil }
            } message: {
                Text("文件夹内的记录不会被删除，会移回「未归档」。")
            }
        }
    }
}
