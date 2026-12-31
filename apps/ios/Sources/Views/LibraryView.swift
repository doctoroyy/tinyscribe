import SwiftUI

struct LibraryView: View {
    let transcriptStore: TranscriptStore
    let modelManager: ModelManager
    let correctionService: TranscriptCorrectionService
    let vocabularyStore: CustomVocabularyStore
    let promptStore: CustomPromptStore
    let entitlementManager: EntitlementManager
    let openModelsTab: () -> Void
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

    private var filterTitle: String {
        switch folderFilter {
        case .all: return "全部记录"
        case .unfiled: return "未归档"
        case .folder(let id): return transcriptStore.folder(id: id)?.name ?? "全部记录"
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                filterBar
                recordList
                if isSelecting {
                    selectionBar
                }
            }
            .navigationTitle("转录记录")
            .searchable(text: $searchText, prompt: "搜索标题、转写正文、标签或说话人")
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        showFolders = true
                    } label: {
                        Image(systemName: "folder.badge.gearshape")
                    }
                    .accessibilityLabel("管理文件夹")

                    Button(isSelecting ? "完成" : "选择") {
                        isSelecting.toggle()
                        selection.removeAll()
                    }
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

    private var filterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Menu {
                    Button {
                        folderFilter = .all
                    } label: {
                        Label("全部记录", systemImage: "tray.full")
                    }
                    Button {
                        folderFilter = .unfiled
                    } label: {
                        Label("未归档", systemImage: "tray")
                    }
                    ForEach(transcriptStore.folders) { folder in
                        Button {
                            folderFilter = .folder(folder.id)
                        } label: {
                            Label(folder.name, systemImage: "folder")
                        }
                    }
                    Divider()
                    Button {
                        pendingMoveIDs = []
                        showNewFolder = true
                    } label: {
                        Label("新建文件夹", systemImage: "folder.badge.plus")
                    }
                } label: {
                    filterChip(filterTitle, systemImage: "folder.fill", active: folderFilter != .all)
                }

                Menu {
                    Button("全部标签") { selectedTag = nil }
                    ForEach(transcriptStore.allTags, id: \.self) { tag in
                        Button {
                            selectedTag = tag
                        } label: {
                            Label(tag, systemImage: selectedTag == tag ? "checkmark" : "tag")
                        }
                    }
                } label: {
                    filterChip(selectedTag.map { "#\($0)" } ?? "全部标签", systemImage: "tag", active: selectedTag != nil)
                }

                if folderFilter != .all || selectedTag != nil {
                    Button("清除筛选") {
                        folderFilter = .all
                        selectedTag = nil
                    }
                    .font(.caption)
                }
            }
            .padding(.horizontal)
            .padding(.vertical, 8)
        }
    }

    private func filterChip(_ title: String, systemImage: String, active: Bool) -> some View {
        Label(title, systemImage: systemImage)
            .font(.subheadline.weight(.medium))
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(active ? Color.accentColor.opacity(0.16) : Color(.secondarySystemGroupedBackground), in: Capsule())
    }

    @ViewBuilder
    private var recordList: some View {
        if items.isEmpty {
            ContentUnavailableView {
                Label(searchText.isEmpty && folderFilter == .all && selectedTag == nil ? "暂无转录记录" : "未找到匹配记录", systemImage: "text.bubble")
            } description: {
                Text(searchText.isEmpty && folderFilter == .all && selectedTag == nil ? "录音或导入音视频后，转录内容会自动保存在这里。" : "尝试更换搜索关键词或筛选条件。")
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            List {
                ForEach(items) { record in
                    if isSelecting {
                        Button {
                            if selection.contains(record.id) {
                                selection.remove(record.id)
                            } else {
                                selection.insert(record.id)
                            }
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: selection.contains(record.id) ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(Color.accentColor)
                                row(record)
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
                            row(record)
                        }
                        .contextMenu {
                            destinationMenu(ids: [record.id])
                        }
                        .swipeActions(edge: .leading) {
                            Button {
                                transcriptStore.togglePin(record)
                            } label: {
                                Label(record.isPinned ? "取消置顶" : "置顶", systemImage: record.isPinned ? "pin.slash" : "pin")
                            }
                            .tint(.orange)
                        }
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) {
                                transcriptStore.delete(record)
                            } label: {
                                Label("删除", systemImage: "trash")
                            }
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
        }
    }

    private func row(_ record: TranscriptRecord) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            TranscriptRowView(record: record)
            if transcriptStore.folder(id: record.folderID) != nil || !record.tags.isEmpty {
                HStack(spacing: 8) {
                    if let folder = transcriptStore.folder(id: record.folderID) {
                        Label(folder.name, systemImage: "folder")
                    }
                    if !record.tags.isEmpty {
                        Text(record.tags.map { "#\($0)" }.joined(separator: " "))
                    }
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }
        }
    }

    private var selectionBar: some View {
        HStack {
            Button(selection.count == items.count ? "取消全选" : "全选") {
                if selection.count == items.count {
                    selection.removeAll()
                } else {
                    selection = Set(items.map(\.id))
                }
            }
            Spacer()
            Menu {
                destinationMenu(ids: selection)
            } label: {
                Label("归档到文件夹（\(selection.count)）", systemImage: "folder")
            }
            .disabled(selection.isEmpty)
        }
        .padding()
        .background(.bar)
    }

    @ViewBuilder
    private func destinationMenu(ids: Set<UUID>) -> some View {
        ForEach(transcriptStore.folders) { folder in
            Button {
                move(ids, to: folder.id)
            } label: {
                Label(folder.name, systemImage: "folder")
            }
        }
        Button {
            move(ids, to: nil)
        } label: {
            Label("移至未归档", systemImage: "tray")
        }
        Button {
            pendingMoveIDs = ids
            showNewFolder = true
        } label: {
            Label("新建文件夹并归档", systemImage: "folder.badge.plus")
        }
    }

    private func move(_ ids: Set<UUID>, to folderID: UUID?) {
        transcriptStore.moveRecords(ids: ids, to: folderID)
        if isSelecting {
            selection.removeAll()
            isSelecting = false
        }
    }
}

struct FolderManagementView: View {
    let transcriptStore: TranscriptStore
    @Environment(\.dismiss) private var dismiss
    @State private var newName = ""
    @State private var renaming: Folder?
    @State private var renameText = ""
    @State private var deleting: Folder?

    var body: some View {
        NavigationStack {
            List {
                Section("新建文件夹") {
                    HStack {
                        TextField("例如：项目会议", text: $newName)
                        Button("添加") {
                            if transcriptStore.createFolder(name: newName) != nil {
                                newName = ""
                            }
                        }
                        .disabled(newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
                Section {
                    if transcriptStore.folders.isEmpty {
                        Text("还没有文件夹").foregroundStyle(.secondary)
                    }
                    ForEach(transcriptStore.folders) { folder in
                        HStack {
                            Label(folder.name, systemImage: "folder")
                            Spacer()
                            Text("\(transcriptStore.records.filter { $0.folderID == folder.id }.count)")
                                .foregroundStyle(.secondary)
                            Menu {
                                Button("重命名") {
                                    renameText = folder.name
                                    renaming = folder
                                }
                                Button("删除文件夹", role: .destructive) {
                                    deleting = folder
                                }
                            } label: {
                                Image(systemName: "ellipsis.circle")
                            }
                            .accessibilityLabel("管理 \(folder.name)")
                        }
                        .swipeActions {
                            Button(role: .destructive) {
                                deleting = folder
                            } label: {
                                Label("删除", systemImage: "trash")
                            }
                        }
                    }
                } header: {
                    Text("我的文件夹")
                } footer: {
                    Text("删除文件夹不会删除其中的转录记录，这些记录会移至未归档。")
                }
                if let error = transcriptStore.organizationError {
                    Text(error).foregroundStyle(.red)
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

private struct TranscriptRowView: View {
    let record: TranscriptRecord

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                if record.isPinned {
                    Image(systemName: "pin.fill")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                }
                Text(record.title)
                    .font(.headline)
                    .lineLimit(1)
                Spacer()
                if record.hasSummary {
                    Label("摘要", systemImage: "list.bullet.rectangle.portrait")
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.teal.opacity(0.14), in: Capsule())
                        .foregroundStyle(.teal)
                }
                if record.hasCorrection {
                    Label("AI 修正", systemImage: "sparkles")
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.indigo.opacity(0.14), in: Capsule())
                        .foregroundStyle(.indigo)
                }
            }

            let preview = record.correctedText ?? record.fullText
            if !preview.isEmpty {
                Text(preview)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }

            HStack(spacing: 10) {
                Label(TranscriptExporter.formatClock(record.duration), systemImage: "clock")
                Label(ModelCatalog.languageLabel(for: record.languageCode), systemImage: "globe")
                Spacer()
                Text(record.createdAt, style: .date)
            }
            .font(.caption)
            .foregroundStyle(.tertiary)
        }
        .padding(.vertical, 4)
    }
}
