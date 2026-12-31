import SwiftUI

struct TranscriptOrganizationCard: View {
    @Binding var record: TranscriptRecord
    let transcriptStore: TranscriptStore
    @State private var showEditor = false

    var body: some View {
        Button {
            showEditor = true
        } label: {
            HStack(alignment: .center, spacing: 10) {
                Image(systemName: "folder")
                    .foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: 4) {
                    Text(transcriptStore.folder(id: record.folderID)?.name ?? "未归档")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)
                    Text(record.tags.isEmpty ? "添加标签" : record.tags.map { "#" + $0 }.joined(separator: " "))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.leading)
                }
                Spacer()
                Text("归档与标签")
                    .font(.caption)
                    .foregroundStyle(Color.accentColor)
                Image(systemName: "chevron.right")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .padding(14)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
        }
        .buttonStyle(.plain)
        .sheet(isPresented: $showEditor) {
            TranscriptOrganizationEditor(record: $record, transcriptStore: transcriptStore)
        }
    }
}

private struct TranscriptOrganizationEditor: View {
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
                        Text(error).font(.caption).foregroundStyle(.red)
                    }
                }

                Section {
                    HStack {
                        TextField("输入标签，用逗号分隔", text: $newTags)
                            .onSubmit { addTags() }
                        Button("添加") { addTags() }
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
                        addTags()
                        record.folderID = transcriptStore.folder(id: folderID)?.id
                        record.tags = TranscriptOrganization.normalizeTags(tags)
                        transcriptStore.save(record)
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

    private func addTags() {
        tags = TranscriptOrganization.normalizeTags(tags + TranscriptOrganization.parseTags(newTags))
        newTags = ""
    }
}

struct SpeakerDiarizationCard: View {
    let record: TranscriptRecord
    let audioAvailable: Bool
    let isRunning: Bool
    let disabled: Bool
    let run: () -> Void
    let cancel: () -> Void
    let clear: () -> Void
    let rename: (String, String) -> Void

    @State private var renaming: TranscriptSpeaker?
    @State private var newName = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("端侧说话人区分", systemImage: "person.2.wave.2")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.orange)
                Spacer()
                if isRunning {
                    ProgressView().controlSize(.small)
                    Button("取消", role: .cancel) { cancel() }
                        .font(.caption)
                } else {
                    Button(record.speakers.isEmpty ? "开始区分" : "重新区分") { run() }
                        .buttonStyle(.borderedProminent)
                        .tint(.orange)
                        .controlSize(.small)
                        .disabled(!audioAvailable || record.segments.isEmpty || disabled)
                }
            }
            if record.speakers.isEmpty {
                Text(audioAvailable && !record.segments.isEmpty
                     ? "在本机根据声音特征区分不同说话人，音频不会上传。标注会用于摘要和导出。"
                     : "需要保留原始音频及带时间戳的转写分段，才能进行离线说话人区分。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(record.speakers) { speaker in
                    Button {
                        newName = speaker.label
                        renaming = speaker
                    } label: {
                        HStack {
                            Circle()
                                .fill(SpeakerColors.color(for: speaker.id, in: record))
                                .frame(width: 8, height: 8)
                            Text(speaker.label)
                                .foregroundStyle(.primary)
                            Spacer()
                            Text("\(speaker.segmentCount) 段")
                                .foregroundStyle(.secondary)
                            Image(systemName: "pencil")
                                .foregroundStyle(.secondary)
                        }
                        .font(.caption)
                    }
                    .buttonStyle(.plain)
                    .disabled(isRunning)
                }
                Button("清除说话人标记", role: .destructive) { clear() }
                    .font(.caption2)
                    .disabled(isRunning)
            }
        }
        .padding(14)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
        .alert("重命名说话人", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("说话人名称", text: $newName)
            Button("取消", role: .cancel) { renaming = nil }
            Button("保存") {
                if let speaker = renaming {
                    rename(speaker.id, newName)
                }
                renaming = nil
            }
        } message: {
            Text("整篇转录中该说话人的所有分段都会同步更新。")
        }
    }
}

enum SpeakerColors {
    static func color(for id: String?, in record: TranscriptRecord) -> Color {
        let palette: [Color] = [.orange, .blue, .purple, .green, .pink, .teal, .indigo, .brown]
        guard let id, let index = record.speakers.firstIndex(where: { $0.id == id }) else { return .secondary }
        return palette[index % palette.count]
    }
}
