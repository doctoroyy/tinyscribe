import SwiftUI

struct LibraryView: View {
    let transcriptStore: TranscriptStore
    let modelManager: ModelManager
    let correctionService: TranscriptCorrectionService
    let vocabularyStore: CustomVocabularyStore
    let promptStore: CustomPromptStore
    let entitlementManager: EntitlementManager
    let openModelsTab: () -> Void
    var openRecordTab: () -> Void = {}
    var openImportTab: () -> Void = {}

    @State private var searchText = ""
    @State private var folderFilter: TranscriptFolderFilter = .all
    @State private var selectedTag: String?
    @State private var isSelecting = false
    @State private var selection: Set<UUID> = []
    @State private var showFolders = false
    @State private var showNewFolder = false
    @State private var newFolderName = ""
    @State private var pendingMoveIDs: Set<UUID> = []

    private var items: [TranscriptRecord] {
        transcriptStore.filtered(query: searchText, folder: folderFilter, tag: selectedTag)
    }

    private func count(for filter: TranscriptFolderFilter) -> Int {
        transcriptStore.filtered(query: "", folder: filter, tag: nil).count
    }

    var body: some View {
        NavigationStack {
            ZStack(alignment: .bottom) {
                TSTheme.canvas.ignoresSafeArea()

                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        editorialHeader
                        searchField
                        filterPillsSection

                        if items.isEmpty {
                            emptyStateCard
                                .padding(.top, 12)
                        } else {
                            LazyVStack(spacing: 12) {
                                ForEach(items) { record in
                                    recordCardContainer(record)
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, isSelecting ? 156 : 104)
                }

                if isSelecting {
                    selectionBar
                        .padding(.horizontal, 16)
                        .padding(.bottom, 88)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .toolbar(.hidden, for: .navigationBar)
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
            .alert("提示", isPresented: Binding(
                get: { transcriptStore.organizationError != nil && !showFolders },
                set: { if !$0 { transcriptStore.organizationError = nil } }
            )) {
                Button("确定", role: .cancel) {}
            } message: {
                Text(transcriptStore.organizationError ?? "")
            }
        }
    }

    // MARK: - Editorial Header

    private var editorialHeader: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text("声记")
                        .font(.system(size: 30, weight: .bold, design: .rounded))
                        .foregroundStyle(TSTheme.inkPrimary)

                    TSBadge(
                        text: "100% 本地",
                        systemImage: "lock.shield.fill",
                        tint: TSTheme.privacyGreen
                    )
                }

                Text("\(transcriptStore.records.count) 条离线笔记 · 数据仅存于本机")
                    .font(.caption)
                    .foregroundStyle(TSTheme.inkSecondary)
            }

            Spacer()

            HStack(spacing: 8) {
                headerIconButton(systemImage: "folder.badge.plus", label: "新建文件夹") {
                    pendingMoveIDs = []
                    showNewFolder = true
                }

                headerIconButton(systemImage: "folder", label: "管理文件夹") {
                    showFolders = true
                }

                Button {
                    TSHaptics.impact(.light)
                    withAnimation(.easeInOut(duration: 0.2)) {
                        isSelecting.toggle()
                        selection.removeAll()
                    }
                } label: {
                    Text(isSelecting ? "完成" : "选择")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(isSelecting ? .white : TSTheme.inkPrimary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(
                            Capsule(style: .continuous)
                                .fill(isSelecting ? AnyShapeStyle(TSTheme.aiGradient) : AnyShapeStyle(TSTheme.surface))
                        )
                        .overlay(
                            Capsule(style: .continuous)
                                .strokeBorder(isSelecting ? Color.clear : TSTheme.border, lineWidth: 0.8)
                        )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.top, 4)
    }

    private func headerIconButton(systemImage: String, label: String, action: @escaping () -> Void) -> some View {
        Button {
            TSHaptics.impact(.light)
            action()
        } label: {
            Image(systemName: systemImage)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(TSTheme.inkPrimary)
                .frame(width: 34, height: 34)
                .background(TSTheme.surface, in: Circle())
                .overlay(Circle().strokeBorder(TSTheme.border, lineWidth: 0.8))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    // MARK: - Search Field

    private var searchField: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(TSTheme.inkTertiary)

            TextField("搜索标题、转写正文、标签或说话人", text: $searchText)
                .font(.subheadline)
                .foregroundStyle(TSTheme.inkPrimary)
                .submitLabel(.search)

            if !searchText.isEmpty {
                Button {
                    searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.subheadline)
                        .foregroundStyle(TSTheme.inkTertiary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background(TSTheme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(TSTheme.border, lineWidth: 0.8)
        )
    }

    // MARK: - Folder & Tag Pills

    private var filterPillsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    folderPill(
                        title: "全部",
                        count: transcriptStore.records.count,
                        systemImage: "tray.full.fill",
                        isSelected: folderFilter == .all
                    ) {
                        folderFilter = .all
                    }

                    folderPill(
                        title: "未归档",
                        count: count(for: .unfiled),
                        systemImage: "tray",
                        isSelected: folderFilter == .unfiled
                    ) {
                        folderFilter = .unfiled
                    }

                    ForEach(transcriptStore.folders) { folder in
                        folderPill(
                            title: folder.name,
                            count: count(for: .folder(folder.id)),
                            systemImage: "folder.fill",
                            isSelected: folderFilter == .folder(folder.id)
                        ) {
                            folderFilter = .folder(folder.id)
                        }
                    }
                }
                .padding(.vertical, 2)
            }

            if !transcriptStore.allTags.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        if selectedTag != nil {
                            Button {
                                selectedTag = nil
                            } label: {
                                Label("全部标签", systemImage: "xmark")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(TSTheme.inkSecondary)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(TSTheme.surfaceSecondary, in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }

                        ForEach(Array(transcriptStore.allTags.enumerated()), id: \.element) { idx, tag in
                            let tint = TSTheme.speakerPalette[idx % TSTheme.speakerPalette.count]
                            let active = selectedTag == tag
                            Button {
                                TSHaptics.impact(.light)
                                selectedTag = active ? nil : tag
                            } label: {
                                Text("#\(tag)")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(active ? .white : tint)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(
                                        Capsule(style: .continuous)
                                            .fill(active ? tint : tint.opacity(0.12))
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

    private func folderPill(
        title: String,
        count: Int,
        systemImage: String,
        isSelected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            TSHaptics.impact(.light)
            withAnimation(.easeInOut(duration: 0.16)) {
                action()
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: systemImage)
                    .font(.system(size: 11, weight: .semibold))
                Text(title)
                    .font(.caption.weight(.semibold))
                Text("\(count)")
                    .font(.caption2.weight(.bold).monospacedDigit())
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(
                        Capsule().fill(isSelected ? Color.white.opacity(0.22) : TSTheme.surfaceSecondary)
                    )
            }
            .foregroundStyle(isSelected ? .white : TSTheme.inkPrimary)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(
                Capsule(style: .continuous)
                    .fill(isSelected ? AnyShapeStyle(TSTheme.aiGradient) : AnyShapeStyle(TSTheme.surface))
            )
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(isSelected ? Color.clear : TSTheme.border, lineWidth: 0.8)
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Note Card Container

    @ViewBuilder
    private func recordCardContainer(_ record: TranscriptRecord) -> some View {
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
        } else {
            NavigationLink {
                TranscriptDetailView(
                    record: record,
                    transcriptStore: transcriptStore,
                    modelManager: modelManager,
                    correctionService: correctionService,
                    vocabularyStore: vocabularyStore,
                    promptStore: promptStore,
                    entitlementManager: entitlementManager,
                    openModelsTab: openModelsTab
                )
            } label: {
                TranscriptNoteCard(
                    record: record,
                    folderName: transcriptStore.folder(id: record.folderID)?.name
                )
            }
            .buttonStyle(.plain)
            .contextMenu {
                Button {
                    transcriptStore.togglePin(record)
                } label: {
                    Label(record.isPinned ? "取消置顶" : "置顶笔记", systemImage: record.isPinned ? "pin.slash" : "pin")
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

    // MARK: - Empty State Card

    private var emptyStateCard: some View {
        let isFiltered = !searchText.isEmpty || folderFilter != .all || selectedTag != nil
        return VStack(spacing: 16) {
            ZStack {
                Circle()
                    .fill(TSTheme.aiIndigo.opacity(0.12))
                    .frame(width: 68, height: 68)
                Image(systemName: isFiltered ? "magnifyingglass" : "waveform.and.mic")
                    .font(.system(size: 28, weight: .semibold))
                    .foregroundStyle(TSTheme.aiIndigo)
            }

            VStack(spacing: 6) {
                Text(isFiltered ? "未找到匹配的记录" : "开始你的第一条离线语音笔记")
                    .font(.headline)
                    .foregroundStyle(TSTheme.inkPrimary)
                Text(
                    isFiltered
                        ? "尝试更换搜索关键词或清除文件夹、标签筛选条件。"
                        : "端侧实时转写、自动纠错与摘要待办，所有音频与文字全程留在本机。"
                )
                .font(.subheadline)
                .foregroundStyle(TSTheme.inkSecondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 8)
            }

            if isFiltered {
                Button {
                    searchText = ""
                    folderFilter = .all
                    selectedTag = nil
                } label: {
                    Text("清除所有筛选")
                        .font(.subheadline.weight(.semibold))
                }
                .buttonStyle(TSGradientButtonStyle())
            } else {
                HStack(spacing: 10) {
                    Button {
                        TSHaptics.impact(.medium)
                        openRecordTab()
                    } label: {
                        Label("开始离线录音", systemImage: "mic.fill")
                    }
                    .buttonStyle(TSGradientButtonStyle(gradient: TSTheme.recordGradient))

                    Button {
                        TSHaptics.impact(.light)
                        openImportTab()
                    } label: {
                        Label("导入音视频", systemImage: "square.and.arrow.down")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(TSTheme.inkPrimary)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 11)
                            .background(TSTheme.surfaceSecondary, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .tsCardStyle(cornerRadius: TSTheme.radiusLarge, padding: 26)
    }

    // MARK: - Batch Selection Bar

    private var selectionBar: some View {
        HStack(spacing: 12) {
            Text("已选 \(selection.count) 项")
                .font(.subheadline.weight(.semibold).monospacedDigit())
                .foregroundStyle(TSTheme.inkPrimary)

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
                Label("移至文件夹", systemImage: "folder")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(TSTheme.aiIndigo)
            }
            .disabled(selection.isEmpty)

            Button(role: .destructive) {
                for id in selection {
                    if let record = transcriptStore.records.first(where: { $0.id == id }) {
                        transcriptStore.delete(record)
                    }
                }
                selection.removeAll()
                isSelecting = false
            } label: {
                Label("删除", systemImage: "trash")
                    .font(.subheadline.weight(.semibold))
            }
            .disabled(selection.isEmpty)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(TSTheme.border, lineWidth: 0.8)
        )
        .shadow(color: .black.opacity(0.12), radius: 12, x: 0, y: 4)
    }

    private func move(_ ids: Set<UUID>, to folderID: UUID?) {
        transcriptStore.moveRecords(ids: ids, to: folderID)
        selection.removeAll()
        isSelecting = false
    }
}

// MARK: - Rich Note Card

private struct TranscriptNoteCard: View {
    let record: TranscriptRecord
    let folderName: String?

    /// Only the first couple of lines are ever displayed (lineLimit 2), so never trim/scan the whole
    /// multi-hour transcript body: inspect a short prefix instead.
    private static let previewPrefixLength = 240

    private static func previewPrefix(_ text: String) -> String {
        String(text.prefix(previewPrefixLength)).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func hasVisibleText(_ text: String?) -> Bool {
        guard let text else { return false }
        // A non-empty body is non-blank unless its leading prefix is blank; check a bounded prefix first.
        let head = text.prefix(previewPrefixLength)
        if head.contains(where: { !$0.isWhitespace }) { return true }
        return head.count == text.count ? false : !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var previewInfo: (text: String, badge: String?, tint: Color) {
        if let summary = record.summaryText, Self.hasVisibleText(summary) {
            return (Self.previewPrefix(summary), "AI 摘要", TSTheme.aiIndigo)
        }
        if let corrected = record.correctedText, Self.hasVisibleText(corrected) {
            return (Self.previewPrefix(corrected), "AI 修正", TSTheme.aiViolet)
        }
        return (Self.previewPrefix(record.fullText), nil, TSTheme.inkSecondary)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Top Row: Pin + Title + Duration Pill
            HStack(alignment: .center, spacing: 6) {
                if record.isPinned {
                    Image(systemName: "pin.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(TSTheme.warmAmber)
                }

                Text(record.title)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(TSTheme.inkPrimary)
                    .lineLimit(1)

                Spacer(minLength: 8)

                HStack(spacing: 4) {
                    Image(systemName: record.sourceType == .microphone ? "waveform" : "doc.fill")
                        .font(.system(size: 10, weight: .semibold))
                    Text(TranscriptExporter.formatClock(record.duration))
                        .font(.caption2.weight(.semibold).monospacedDigit())
                }
                .foregroundStyle(TSTheme.inkSecondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(TSTheme.surfaceSecondary, in: Capsule())
            }

            // Middle Preview (2 lines)
            let preview = previewInfo
            if !preview.text.isEmpty {
                Text(preview.text)
                    .font(.subheadline)
                    .foregroundStyle(TSTheme.inkSecondary)
                    .lineSpacing(3)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
            }

            // Footer: Badges, Speakers, Tags & Date
            HStack(spacing: 6) {
                if let badge = preview.badge {
                    TSBadge(text: badge, systemImage: "sparkles", tint: preview.tint)
                }

                if !record.speakers.isEmpty {
                    TSBadge(
                        text: "\(record.speakers.count) 人",
                        systemImage: "person.2.fill",
                        tint: TSTheme.warmAmber
                    )
                }

                if let folderName {
                    TSBadge(text: folderName, systemImage: "folder.fill", tint: TSTheme.inkSecondary)
                }

                ForEach(Array(record.tags.prefix(2).enumerated()), id: \.element) { idx, tag in
                    let tint = TSTheme.speakerPalette[idx % TSTheme.speakerPalette.count]
                    Text("#\(tag)")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(tint)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                Text(record.createdAt, format: .dateTime.month(.abbreviated).day().hour().minute())
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(TSTheme.inkTertiary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .tsCardStyle(cornerRadius: TSTheme.radiusMedium, padding: 15)
    }
}

// MARK: - Folder Management Sheet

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
                                Label(folder.name, systemImage: "folder.fill")
                                    .foregroundStyle(TSTheme.inkPrimary)
                                Spacer()
                                Button("重命名") {
                                    renameText = folder.name
                                    renaming = folder
                                }
                                .buttonStyle(.borderless)
                                .font(.caption)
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
