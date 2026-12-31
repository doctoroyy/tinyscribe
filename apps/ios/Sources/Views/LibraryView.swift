import SwiftUI

struct LibraryView: View {
    let transcriptStore: TranscriptStore
    @State private var searchQuery = ""

    private var filteredRecords: [TranscriptRecord] {
        transcriptStore.filtered(query: searchQuery)
    }

    var body: some View {
        NavigationStack {
            Group {
                if filteredRecords.isEmpty {
                    ContentUnavailableView(
                        searchQuery.isEmpty ? "暂无转录记录" : "未找到匹配结果",
                        systemImage: searchQuery.isEmpty ? "waveform" : "magnifyingglass",
                        description: Text(searchQuery.isEmpty ? "在「实时录制」或「文件导入」完成转录后会自动保存在这里。" : "请尝试其他关键词。")
                    )
                } else {
                    List {
                        ForEach(filteredRecords) { record in
                            NavigationLink {
                                TranscriptDetailView(record: record, transcriptStore: transcriptStore)
                            } label: {
                                TranscriptRow(record: record)
                            }
                            .swipeActions(edge: .leading) {
                                Button {
                                    transcriptStore.togglePin(record)
                                } label: {
                                    Label(record.isPinned ? "取消置顶" : "置顶", systemImage: record.isPinned ? "pin.slash" : "pin")
                                }
                                .tint(.orange)
                            }
                            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                Button(role: .destructive) {
                                    transcriptStore.delete(record)
                                } label: {
                                    Label("删除", systemImage: "trash")
                                }
                            }
                        }
                    }
                    .listStyle(.insetGrouped)
                }
            }
            .navigationTitle("转录记录")
            .searchable(text: $searchQuery, prompt: "搜索标题或转录正文")
        }
    }
}

private struct TranscriptRow: View {
    let record: TranscriptRecord

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                if record.isPinned {
                    Image(systemName: "pin.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
                Text(record.title)
                    .font(.headline)
                    .lineLimit(1)
                Spacer()
                Text(TranscriptExporter.formatClock(record.duration))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            if !record.fullText.isEmpty {
                Text(record.fullText)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }

            HStack(spacing: 8) {
                Label(
                    record.sourceType == .microphone ? "麦克风" : "导入文件",
                    systemImage: record.sourceType == .microphone ? "mic" : "doc.text"
                )
                .font(.caption2)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(.quaternary, in: Capsule())

                Text(ModelCatalog.languageLabel(for: record.languageCode))
                    .font(.caption2)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.accentColor.opacity(0.12), in: Capsule())

                Spacer()

                Text(record.createdAt, style: .date)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.vertical, 4)
    }
}
