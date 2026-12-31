import SwiftUI

/// 单主屏「记录」：系统导航栏 + 系统搜索 + 原生安全区底栏（中央唯一一颗录音键）。
struct LibraryView: View {
    let transcriptStore: TranscriptStore
    let modelManager: ModelManager
    let correctionService: TranscriptCorrectionService
    let vocabularyStore: CustomVocabularyStore
    let promptStore: CustomPromptStore
    let entitlementManager: EntitlementManager
    @Bindable var recordingSession: RecordingSessionController
    @Bindable var importSession: ImportSessionController
    @Binding var path: [UUID]
    let openImport: () -> Void
    let openSettings: () -> Void

    @State private var searchText = ""
    @State private var folderFilter: TranscriptFolderFilter = .all
    @State private var selectedTag: String?
    @State private var isSelecting = false
    @State private var selection: Set<UUID> = []
    @State private var showFolders = false
    @State private var showNewFolder = false
    @State private var newFolderName = ""
    @State private var pendingMoveIDs: Set<UUID> = []
    @State private var confirmBatchDelete = false
    @State private var scrollToTopSerial = 0

    private var items: [TranscriptRecord] {
        transcriptStore.filtered(query: searchText, folder: folderFilter, tag: selectedTag)
    }

    private var isFiltered: Bool {
        !searchText.isEmpty || folderFilter != .all || selectedTag != nil
    }

    private var missingCoreModel: Bool {
        modelManager.installedLanguages.isEmpty || !modelManager.isReady(for: modelManager.selectedLanguageCode)
    }

    private func count(for filter: TranscriptFolderFilter) -> Int {
        transcriptStore.filtered(query: "", folder: filter, tag: nil).count
    }

    private var folderTitle: String {
        switch folderFilter {
        case .all: return "全部记录"
        case .unfiled: return "未归档"
        case .folder(let id): return transcriptStore.folder(id: id)?.name ?? "全部记录"
        }
    }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollViewReader { proxy in
                List {
                    topAnchor
                    if missingCoreModel {
                        missingModelBanner
                            .plainRow()
                    }
                    if let tag = selectedTag {
                        activeTagChip(tag)
                            .plainRow()
                    }
                    if items.isEmpty {
                        emptyState
                            .plainRow()
                    } else {
                        ForEach(items) { record in
                            recordRow(record)
                                .plainRow()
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
            .navigationTitle("记录")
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
                        openModelsTab: openSettings
                    )
                } else {
                    Text("这条记录已被删除")
                        .foregroundStyle(TSTheme.inkSecondary)
                }
            }
            .sheet(isPresented: $showFolders) {
                FolderManagementView(transcriptStore: transcriptStore)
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
                            move(pendingMoveIDs, to: folder.id)
                        }
                    }
                    newFolderName = ""
                    pendingMoveIDs = []
                }
            }
            .confirmationDialog("删除所选的 \(selection.count) 条记录？", isPresented: $confirmBatchDelete, titleVisibility: .visible) {
                Button("删除", role: .destructive) {
                    for id in selection {
                        if let record = transcriptStore.records.first(where: { $0.id == id }) {
                            transcriptStore.delete(record)
                        }
                    }
                    selection.removeAll()
                    isSelecting = false
                }
                Button("取消", role: .cancel) {}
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
            .plainRow()
    }

    // MARK: - Navigation Bar

    @ToolbarContentBuilder
    private var navigationToolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            folderMenu
        }
        ToolbarItemGroup(placement: .topBarTrailing) {
            Button {
                TSHaptics.impact(.light)
                openImport()
            } label: {
                Image(systemName: "plus")
            }
            .accessibilityLabel("导入音视频")

            moreMenu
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
                    .font(.body.weight(.medium))
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.system(size: 11, weight: .semibold))
            }
            .foregroundStyle(TSTheme.inkPrimary)
        }
        .accessibilityLabel("文件夹：\(folderTitle)")
    }

    private var moreMenu: some View {
        Menu {
            Button {
                openSettings()
            } label: {
                Label("设置", systemImage: "gearshape")
            }
            Button {
                showFolders = true
            } label: {
                Label("管理文件夹", systemImage: "folder")
            }
            Button {
                toggleSelecting()
            } label: {
                Label(isSelecting ? "完成选择" : "选择记录", systemImage: "checkmark.circle")
            }
            if recordingSession.isActive {
                Divider()
                Button {
                    recordingSession.isStagePresented = true
                } label: {
                    Label("回到录音", systemImage: "waveform")
                }
            }
            if importSession.isProcessing {
                Button {
                    openImport()
                } label: {
                    Label("查看导入进度", systemImage: "square.and.arrow.down")
                }
            }
        } label: {
            Image(systemName: "ellipsis.circle")
        }
        .accessibilityLabel("更多")
    }

    // MARK: - Banners

    private var missingModelBanner: some View {
        Button {
            openSettings()
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "arrow.down.circle")
                    .font(.system(size: 18))
                    .foregroundStyle(TSTheme.inkSecondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text("下载离线语音模型后即可录音")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(TSTheme.inkPrimary)
                    Text("中文模型约 35 MB，下载后全程离线")
                        .font(.caption)
                        .foregroundStyle(TSTheme.inkTertiary)
                }
                Spacer()
                Text("去下载")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(TSTheme.aiIndigo)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(TSTheme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func activeTagChip(_ tag: String) -> some View {
        HStack {
            Button {
                selectedTag = nil
            } label: {
                HStack(spacing: 6) {
                    Text("#\(tag)")
                        .font(.footnote.weight(.medium))
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                }
                .foregroundStyle(TSTheme.inkPrimary)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(TSTheme.surfaceSecondary, in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("清除标签筛选 #\(tag)")
            Spacer()
        }
    }

    // MARK: - Rows

    @ViewBuilder
    private func recordRow(_ record: TranscriptRecord) -> some View {
        if isSelecting {
            let isChecked = selection.contains(record.id)
            Button {
                TSHaptics.impact(.light)
                if isChecked {
                    selection.remove(record.id)
                } else {
                    selection.insert(record.id)
                }
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: isChecked ? "checkmark.circle.fill" : "circle")
                        .font(.title3)
                        .foregroundStyle(isChecked ? TSTheme.aiIndigo : TSTheme.inkTertiary)
                    TranscriptNoteCard(
                        record: record,
                        folderName: transcriptStore.folder(id: record.folderID)?.name
                    )
                }
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isChecked ? .isSelected : [])
        } else {
            Button {
                path.append(record.id)
            } label: {
                TranscriptNoteCard(
                    record: record,
                    folderName: transcriptStore.folder(id: record.folderID)?.name
                )
            }
            .buttonStyle(.plain)
            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                Button(role: .destructive) {
                    transcriptStore.delete(record)
                } label: {
                    Label("删除", systemImage: "trash")
                }
            }
            .swipeActions(edge: .leading, allowsFullSwipe: true) {
                Button {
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

                Menu {
                    Button {
                        move([record.id], to: nil)
                    } label: {
                        Label("未归档", systemImage: "tray")
                    }
                    ForEach(transcriptStore.folders) { folder in
                        Button {
                            move([record.id], to: folder.id)
                        } label: {
                            Label(folder.name, systemImage: "folder")
                        }
                    }
                    Divider()
                    Button {
                        pendingMoveIDs = [record.id]
                        showNewFolder = true
                    } label: {
                        Label("新建文件夹…", systemImage: "folder.badge.plus")
                    }
                } label: {
                    Label("移动到文件夹", systemImage: "folder")
                }

                Divider()

                Button(role: .destructive) {
                    transcriptStore.delete(record)
                } label: {
                    Label("删除记录", systemImage: "trash")
                }
            }
        }
    }

    // MARK: - Empty State

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: isFiltered ? "magnifyingglass" : "waveform")
                .font(.system(size: 32, weight: .light))
                .foregroundStyle(TSTheme.inkTertiary)
                .padding(.bottom, 4)
            Text(isFiltered ? "没有匹配的记录" : "还没有记录")
                .font(.headline)
                .foregroundStyle(TSTheme.inkPrimary)
            Text(isFiltered ? "换个关键词，或清除筛选条件。" : "点下方录音键开始录音，或点右上角 ＋ 导入音视频。")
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
                .foregroundStyle(TSTheme.aiIndigo)
                .padding(.top, 6)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 72)
    }

    // MARK: - Bottom Bar

    private var bottomArea: some View {
        VStack(spacing: 0) {
            ActivityStatusStrip(recordingSession: recordingSession, importSession: importSession, openImport: openImport)
            Divider().overlay(TSTheme.border)
            Group {
                if isSelecting {
                    selectionBar
                } else {
                    homeBar
                }
            }
            .padding(.horizontal, 20)
            .frame(minHeight: 64)
        }
        .background(.bar)
    }

    private var homeBar: some View {
        ZStack {
            HStack {
                Button {
                    toggleSelecting()
                } label: {
                    Text("选择")
                        .font(.body)
                        .foregroundStyle(transcriptStore.records.isEmpty ? TSTheme.inkTertiary : TSTheme.inkPrimary)
                        .frame(minWidth: 44, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(transcriptStore.records.isEmpty)

                Spacer()

                tagFilterMenu
            }

            recordButton
        }
    }

    /// 唯一的录音键：点一次立即开始录音并弹出录音台；录音进行中则展开录音台。
    private var recordButton: some View {
        Button {
            TSHaptics.impact(.medium)
            recordingSession.startOrExpand()
        } label: {
            ZStack {
                Circle()
                    .strokeBorder(TSTheme.recordRed.opacity(0.35), lineWidth: 2.5)
                    .frame(width: 58, height: 58)
                if recordingSession.isActive {
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(TSTheme.recordRed)
                        .frame(width: 18, height: 18)
                        .background(
                            Circle().fill(TSTheme.recordRed.opacity(0.18)).frame(width: 48, height: 48)
                        )
                } else {
                    Circle()
                        .fill(TSTheme.recordRed)
                        .frame(width: 48, height: 48)
                }
            }
            .frame(width: 60, height: 60)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(recordingSession.isActive ? "回到录音" : "开始录音")
    }

    private var tagFilterMenu: some View {
        Menu {
            Button {
                selectedTag = nil
            } label: {
                if selectedTag == nil {
                    Label("全部标签", systemImage: "checkmark")
                } else {
                    Text("全部标签")
                }
            }
            if !transcriptStore.allTags.isEmpty {
                Divider()
                ForEach(transcriptStore.allTags, id: \.self) { tag in
                    Button {
                        selectedTag = (selectedTag == tag) ? nil : tag
                    } label: {
                        if selectedTag == tag {
                            Label("#\(tag)", systemImage: "checkmark")
                        } else {
                            Text("#\(tag)")
                        }
                    }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: selectedTag == nil ? "line.3.horizontal.decrease" : "line.3.horizontal.decrease.circle.fill")
                Text("筛选")
            }
            .font(.body)
            .foregroundStyle(selectedTag == nil ? TSTheme.inkPrimary : TSTheme.aiIndigo)
            .frame(minWidth: 44, minHeight: 44, alignment: .trailing)
            .contentShape(Rectangle())
        }
        .accessibilityLabel("标签筛选")
    }

    private var selectionBar: some View {
        HStack(spacing: 16) {
            Button("完成") {
                toggleSelecting()
            }
            .foregroundStyle(TSTheme.inkPrimary)

            Spacer()

            Text("已选 \(selection.count) 项")
                .font(.subheadline.weight(.medium).monospacedDigit())
                .foregroundStyle(TSTheme.inkSecondary)

            Spacer()

            Menu {
                Button {
                    move(selection, to: nil)
                } label: {
                    Label("未归档", systemImage: "tray")
                }
                ForEach(transcriptStore.folders) { folder in
                    Button {
                        move(selection, to: folder.id)
                    } label: {
                        Label(folder.name, systemImage: "folder")
                    }
                }
                Divider()
                Button {
                    pendingMoveIDs = selection
                    showNewFolder = true
                } label: {
                    Label("新建文件夹并移入…", systemImage: "folder.badge.plus")
                }
            } label: {
                Text("移动")
                    .foregroundStyle(selection.isEmpty ? TSTheme.inkTertiary : TSTheme.aiIndigo)
            }
            .disabled(selection.isEmpty)

            Button("删除", role: .destructive) {
                confirmBatchDelete = true
            }
            .foregroundStyle(selection.isEmpty ? TSTheme.inkTertiary : TSTheme.recordRed)
            .disabled(selection.isEmpty)
        }
        .font(.body)
    }

    private func toggleSelecting() {
        TSHaptics.impact(.light)
        withAnimation(.easeInOut(duration: 0.2)) {
            isSelecting.toggle()
            selection.removeAll()
        }
    }

    private func move(_ ids: Set<UUID>, to folderID: UUID?) {
        transcriptStore.moveRecords(ids: ids, to: folderID)
        selection.removeAll()
        isSelecting = false
    }
}

// MARK: - 录音中 / 导入中 状态条

/// 独立子视图：只读取时长与进度，避免每秒刷新整个列表。
private struct ActivityStatusStrip: View {
    @Bindable var recordingSession: RecordingSessionController
    @Bindable var importSession: ImportSessionController
    let openImport: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            if recordingSession.isMinimized {
                HStack(spacing: 10) {
                    Button {
                        recordingSession.isStagePresented = true
                    } label: {
                        HStack(spacing: 10) {
                            Circle()
                                .fill(recordingSession.isCapturingAudio ? TSTheme.recordRed : TSTheme.inkTertiary)
                                .frame(width: 8, height: 8)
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
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(TSTheme.inkPrimary)
                                .frame(width: 40, height: 36)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(recordingSession.isUserPaused ? "继续录音" : "暂停录音")

                        Button {
                            Task { await recordingSession.stopAndSave() }
                        } label: {
                            RoundedRectangle(cornerRadius: 3, style: .continuous)
                                .fill(TSTheme.recordRed)
                                .frame(width: 14, height: 14)
                                .frame(width: 40, height: 36)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("停止并保存")
                    }
                    Button {
                        recordingSession.isStagePresented = true
                    } label: {
                        Image(systemName: "chevron.up")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(TSTheme.inkTertiary)
                            .frame(width: 28, height: 36)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHidden(true)
                }
                .padding(.horizontal, 20)
            }

            if importSession.isProcessing && !importSession.isSheetPresented {
                Button {
                    openImport()
                } label: {
                    HStack(spacing: 10) {
                        ProgressView()
                            .controlSize(.small)
                        Text(importSession.progressLabel)
                            .font(.subheadline.weight(.medium).monospacedDigit())
                            .foregroundStyle(TSTheme.inkPrimary)
                        Text(importSession.statusText)
                            .font(.footnote)
                            .foregroundStyle(TSTheme.inkTertiary)
                            .lineLimit(1)
                        Spacer()
                        Image(systemName: "chevron.up")
                            .font(.system(size: 12, weight: .semibold))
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
        .background(.bar)
    }
}

private extension View {
    /// 列表行：隐藏分隔线、透明背景、统一左右 20pt 边距与 12pt 卡片间距。
    func plainRow() -> some View {
        self
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 6, leading: 20, bottom: 6, trailing: 20))
    }
}

// MARK: - 记录卡片（标题 / 两行预览 / 一行元数据）

private struct TranscriptNoteCard: View {
    let record: TranscriptRecord
    let folderName: String?

    /// 只显示前两行，最多检查前 240 字，避免长录音正文拖慢列表。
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

    private var previewText: String {
        if let summary = record.summaryText, Self.hasVisibleText(summary) {
            return Self.previewPrefix(summary)
        }
        if let corrected = record.correctedText, Self.hasVisibleText(corrected) {
            return Self.previewPrefix(corrected)
        }
        return Self.previewPrefix(record.fullText)
    }

    private var metaText: String {
        var parts = [
            Self.dateText(record.createdAt),
            TranscriptExporter.formatClock(record.duration)
        ]
        if let folderName, !folderName.isEmpty { parts.append(folderName) }
        if let tag = record.tags.first, !tag.isEmpty { parts.append("#\(tag)") }
        return parts.joined(separator: " · ")
    }

    private static func dateText(_ date: Date) -> String {
        let calendar = Calendar.current
        let time = date.formatted(.dateTime.hour().minute())
        if calendar.isDateInToday(date) { return "今天 \(time)" }
        if calendar.isDateInYesterday(date) { return "昨天 \(time)" }
        if calendar.isDate(date, equalTo: Date(), toGranularity: .year) {
            return date.formatted(.dateTime.month().day()) + " " + time
        }
        return date.formatted(.dateTime.year().month().day())
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                if record.isPinned {
                    Image(systemName: "pin.fill")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(TSTheme.inkTertiary)
                        .accessibilityLabel("已置顶")
                }
                Text(record.title)
                    .font(.system(.body, weight: .semibold))
                    .foregroundStyle(TSTheme.inkPrimary)
                    .lineLimit(1)
            }

            let preview = previewText
            if !preview.isEmpty {
                Text(preview)
                    .font(.subheadline)
                    .foregroundStyle(TSTheme.inkSecondary)
                    .lineSpacing(4)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
            }

            Text(metaText)
                .font(.footnote.monospacedDigit())
                .foregroundStyle(TSTheme.inkTertiary)
                .lineLimit(1)
                .padding(.top, 4)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .tsCardStyle(cornerRadius: 16, padding: 16)
        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

// MARK: - 文件夹管理

private struct FolderManagementView: View {
    let transcriptStore: TranscriptStore
    @Environment(\.dismiss) private var dismiss
    @State private var newName = ""
    @State private var renaming: Folder?
    @State private var renameText = ""
    @State private var deleting: Folder?

    var body: some View {
        NavigationStack {
            Form {
                Section("新建文件夹") {
                    HStack {
                        TextField("输入文件夹名称", text: $newName)
                        Button("创建") {
                            if transcriptStore.createFolder(name: newName) != nil {
                                newName = ""
                            }
                        }
                        .disabled(newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                    if let error = transcriptStore.organizationError {
                        Text(error)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                }

                Section("已有文件夹") {
                    if transcriptStore.folders.isEmpty {
                        Text("还没有文件夹")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(transcriptStore.folders) { folder in
                            HStack {
                                Label(folder.name, systemImage: "folder")
                                    .foregroundStyle(TSTheme.inkPrimary)
                                Spacer()
                                Button("重命名") {
                                    renameText = folder.name
                                    renaming = folder
                                }
                                .buttonStyle(.borderless)
                                .font(.subheadline)
                                Button(role: .destructive) {
                                    deleting = folder
                                } label: {
                                    Image(systemName: "trash")
                                }
                                .buttonStyle(.borderless)
                                .accessibilityLabel("删除文件夹 \(folder.name)")
                            }
                        }
                    }
                }
            }
            .navigationTitle("管理文件夹")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") {
                        transcriptStore.organizationError = nil
                        dismiss()
                    }
                }
            }
            .alert("重命名文件夹", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
                TextField("文件夹名称", text: $renameText)
                Button("取消", role: .cancel) { renaming = nil }
                Button("保存") {
                    if let folder = renaming {
                        transcriptStore.renameFolder(id: folder.id, name: renameText)
                    }
                    renaming = nil
                }
            }
            .confirmationDialog("删除这个文件夹？", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
                Button("删除文件夹", role: .destructive) {
                    if let folder = deleting {
                        transcriptStore.deleteFolder(id: folder.id)
                    }
                    deleting = nil
                }
                Button("取消", role: .cancel) { deleting = nil }
            } message: {
                Text("其中的转录记录会保留并移至未归档。")
            }
        }
    }
}
