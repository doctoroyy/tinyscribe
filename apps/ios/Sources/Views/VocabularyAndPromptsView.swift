import SwiftUI

enum ProToolsTab: String, CaseIterable {
    case vocabulary = "自定义词库"
    case prompts = "自定义提示词"
}

struct VocabularyAndPromptsView: View {
    @Bindable var vocabularyStore: CustomVocabularyStore
    @Bindable var promptStore: CustomPromptStore
    @Bindable var entitlementManager: EntitlementManager
    var initialTab: ProToolsTab = .vocabulary
    var isPresentedInSheet: Bool = false

    @Environment(\.dismiss) private var dismiss
    @State private var activeTab: ProToolsTab
    @State private var showPaywall = false

    // Add / Edit Vocabulary state
    @State private var newTerm = ""
    @State private var newMisrecognized = ""
    @State private var editingVocab: VocabularyEntry?

    // Add / Edit Prompt state
    @State private var showAddPromptSheet = false
    @State private var editingPrompt: CustomPrompt?

    init(
        vocabularyStore: CustomVocabularyStore,
        promptStore: CustomPromptStore,
        entitlementManager: EntitlementManager,
        initialTab: ProToolsTab = .vocabulary,
        isPresentedInSheet: Bool = false
    ) {
        self.vocabularyStore = vocabularyStore
        self.promptStore = promptStore
        self.entitlementManager = entitlementManager
        self.initialTab = initialTab
        self.isPresentedInSheet = isPresentedInSheet
        self._activeTab = State(initialValue: initialTab)
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker("工具", selection: $activeTab) {
                ForEach(ProToolsTab.allCases, id: \.self) { tab in
                    Text(tab.rawValue).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .padding()

            if !entitlementManager.isPro {
                proGateBanner
                    .padding(.horizontal)
                    .padding(.bottom, 8)
            }

            if activeTab == .vocabulary {
                vocabularyList
            } else {
                promptsList
            }
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle(activeTab.rawValue)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if isPresentedInSheet {
                ToolbarItem(placement: .topBarLeading) {
                    Button("完成") { dismiss() }
                }
            }
            if activeTab == .prompts {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        if entitlementManager.isPro {
                            showAddPromptSheet = true
                        } else {
                            showPaywall = true
                        }
                    } label: {
                        Image(systemName: "plus")
                    }
                }
            }
        }
        .sheet(isPresented: $showPaywall) {
            PaywallView(
                entitlementManager: entitlementManager,
                highlightFeature: activeTab == .vocabulary ? .customVocabulary : .customPrompts
            )
        }
        .sheet(isPresented: $showAddPromptSheet) {
            PromptEditorSheet(
                title: "新建自定义提示词",
                initialName: "",
                initialInstruction: ""
            ) { name, instruction in
                promptStore.add(name: name, instruction: instruction)
            }
        }
        .sheet(item: $editingPrompt) { item in
            PromptEditorSheet(
                title: "编辑提示词",
                initialName: item.name,
                initialInstruction: item.instruction
            ) { name, instruction in
                var updated = item
                updated.name = name
                updated.instruction = instruction
                promptStore.update(updated)
            }
        }
        .sheet(item: $editingVocab) { item in
            VocabularyEditorSheet(entry: item) { updated in
                vocabularyStore.update(updated)
            }
        }
    }

    private var proGateBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "crown.fill")
                .foregroundStyle(.orange)
            Text("自定义词库与提示词为 Pro 权益，升级即可生效。")
                .font(.caption)
            Spacer()
            Button("解锁 Pro") {
                showPaywall = true
            }
            .buttonStyle(.borderedProminent)
            .tint(.indigo)
            .controlSize(.mini)
        }
        .padding(10)
        .background(Color.indigo.opacity(0.10), in: RoundedRectangle(cornerRadius: 12))
    }

    private var vocabularyList: some View {
        List {
            Section {
                TextField("优先词 / 专有名词（如：TinyScribe、SwiftUI）", text: $newTerm)
                TextField("常见误识别词（可选，如：声计 → 自动替换为 声记）", text: $newMisrecognized)
                Button {
                    guard entitlementManager.isPro else {
                        showPaywall = true
                        return
                    }
                    vocabularyStore.add(term: newTerm, misrecognized: newMisrecognized)
                    newTerm = ""
                    newMisrecognized = ""
                } label: {
                    Label("添加到词库", systemImage: "plus.circle.fill")
                        .fontWeight(.semibold)
                }
                .disabled(newTerm.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            } header: {
                Text("新增词条")
            } footer: {
                Text("已启用的词条会同时注入 TinyASR 识别偏置、本地大模型纠错提示词，并在输出后执行精确替换。")
            }

            Section {
                if vocabularyStore.entries.isEmpty {
                    Text("尚未添加词条，可添加人名、产品名或行业术语提升准确率。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(vocabularyStore.entries) { entry in
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(entry.term)
                                    .font(.subheadline.weight(.semibold))
                                if entry.hasReplacementRule {
                                    Text("替换规则：\(entry.misrecognized) → \(entry.term)")
                                        .font(.caption)
                                        .foregroundStyle(.indigo)
                                } else {
                                    Text("识别与纠错热词")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            Toggle("", isOn: Binding(
                                get: { entry.isEnabled },
                                set: { _ in vocabularyStore.toggle(id: entry.id) }
                            ))
                            .labelsHidden()
                        }
                        .contentShape(Rectangle())
                        .onTapGesture {
                            if entitlementManager.isPro {
                                editingVocab = entry
                            } else {
                                showPaywall = true
                            }
                        }
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) {
                                vocabularyStore.delete(id: entry.id)
                            } label: {
                                Label("删除", systemImage: "trash")
                            }
                        }
                    }
                }
            } header: {
                Text("已保存词条（\(vocabularyStore.activeEntries.count) 条生效）")
            }
        }
        .listStyle(.insetGrouped)
    }

    private var promptsList: some View {
        List {
            Section {
                ForEach(promptStore.prompts) { item in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Label(item.name, systemImage: item.systemImage)
                                .font(.subheadline.weight(.semibold))
                            Spacer()
                            if item.isBuiltInTemplate {
                                Text("内置模板")
                                    .font(.caption2)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Color.secondary.opacity(0.14), in: Capsule())
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Text(item.instruction)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(3)
                    }
                    .padding(.vertical, 4)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        if entitlementManager.isPro {
                            editingPrompt = item
                        } else {
                            showPaywall = true
                        }
                    }
                    .swipeActions(edge: .trailing) {
                        Button(role: .destructive) {
                            promptStore.delete(id: item.id)
                        } label: {
                            Label("删除", systemImage: "trash")
                        }
                    }
                }
            } header: {
                Text("我的修正提示词")
            } footer: {
                Text("可在录制页和详情页的 AI 修正模式菜单中直接选用，点击词条可编辑。")
            }
        }
        .listStyle(.insetGrouped)
    }
}

private struct VocabularyEditorSheet: View {
    let entry: VocabularyEntry
    let onSave: (VocabularyEntry) -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var term: String
    @State private var misrecognized: String
    @State private var isEnabled: Bool

    init(entry: VocabularyEntry, onSave: @escaping (VocabularyEntry) -> Void) {
        self.entry = entry
        self.onSave = onSave
        self._term = State(initialValue: entry.term)
        self._misrecognized = State(initialValue: entry.misrecognized)
        self._isEnabled = State(initialValue: entry.isEnabled)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("正确写法 / 热词") {
                    TextField("专有名词", text: $term)
                }
                Section("误识别词（可选）") {
                    TextField("触发自动替换的误识别文本", text: $misrecognized)
                }
                Section {
                    Toggle("启用此词条", isOn: $isEnabled)
                }
            }
            .navigationTitle("编辑词条")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("保存") {
                        onSave(VocabularyEntry(id: entry.id, term: term, misrecognized: misrecognized, isEnabled: isEnabled))
                        dismiss()
                    }
                    .disabled(term.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}

private struct PromptEditorSheet: View {
    let title: String
    let onSave: (String, String) -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var name: String
    @State private var instruction: String

    init(title: String, initialName: String, initialInstruction: String, onSave: @escaping (String, String) -> Void) {
        self.title = title
        self.onSave = onSave
        self._name = State(initialValue: initialName)
        self._instruction = State(initialValue: initialInstruction)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("名称") {
                    TextField("如：播客逐字稿、产品需求整理", text: $name)
                }
                Section("修正指令") {
                    TextEditor(text: $instruction)
                        .frame(minHeight: 140)
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("保存") {
                        onSave(name, instruction)
                        dismiss()
                    }
                    .disabled(
                        name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                        instruction.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    )
                }
            }
        }
    }
}
