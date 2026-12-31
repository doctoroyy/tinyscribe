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

    private var items: [TranscriptRecord] {
        transcriptStore.filtered(query: searchText)
    }

    var body: some View {
        NavigationStack {
            Group {
                if items.isEmpty {
                    ContentUnavailableView {
                        Label(searchText.isEmpty ? "暂无转录记录" : "未找到匹配记录", systemImage: "text.bubble")
                    } description: {
                        Text(searchText.isEmpty ? "录音或导入音视频后，转录内容会自动保存在这里。" : "尝试更换搜索关键词。")
                    }
                } else {
                    List {
                        ForEach(items) { record in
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
                                TranscriptRowView(record: record)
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
                    .listStyle(.insetGrouped)
                }
            }
            .navigationTitle("转录记录")
            .searchable(text: $searchText, prompt: "搜索标题、转写正文或 AI 修正内容")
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
