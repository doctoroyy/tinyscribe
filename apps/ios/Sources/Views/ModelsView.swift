import SwiftUI

struct ModelsView: View {
    @Bindable var modelManager: ModelManager
    let correctionService: TranscriptCorrectionService
    let vocabularyStore: CustomVocabularyStore
    let promptStore: CustomPromptStore
    @Bindable var entitlementManager: EntitlementManager

    @State private var searchText = ""
    @State private var showPaywall = false

    private var filteredASRModels: [ASRModelSpec] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return ModelCatalog.allModels }
        return ModelCatalog.allModels.filter {
            $0.displayNameZH.lowercased().contains(q)
            || $0.displayNameEN.lowercased().contains(q)
            || $0.languages.contains { $0.lowercased().contains(q) }
        }
    }

    var body: some View {
        NavigationStack {
            List {
                // Pro membership & power-user tools
                Section {
                    Button {
                        showPaywall = true
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: entitlementManager.isPro ? "checkmark.seal.fill" : "crown.fill")
                                .font(.title2)
                                .foregroundStyle(entitlementManager.isPro ? .green : .indigo)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(entitlementManager.isPro ? "声记 TinyScribe Pro 已解锁" : "升级声记 Pro（一次买断）")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.primary)
                                Text(
                                    entitlementManager.isPro
                                        ? "已畅享无限本地 AI 修正、自定义词库/提示词、SRT/JSON 与批量导入"
                                        : "今日免费本地 AI 修正剩余 \(entitlementManager.remainingFreeCorrectionsToday)/\(entitlementManager.quotaTracker.dailyLimit) 次"
                                )
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                        }
                    }

                    NavigationLink {
                        VocabularyAndPromptsView(
                            vocabularyStore: vocabularyStore,
                            promptStore: promptStore,
                            entitlementManager: entitlementManager,
                            initialTab: .vocabulary
                        )
                    } label: {
                        HStack {
                            Label("自定义词库与替换规则", systemImage: "character.book.closed")
                            Spacer()
                            Text("\(vocabularyStore.activeEntries.count) 条")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }

                    NavigationLink {
                        VocabularyAndPromptsView(
                            vocabularyStore: vocabularyStore,
                            promptStore: promptStore,
                            entitlementManager: entitlementManager,
                            initialTab: .prompts
                        )
                    } label: {
                        HStack {
                            Label("自定义 AI 修正提示词", systemImage: "wand.and.stars")
                            Spacer()
                            Text("\(promptStore.prompts.count) 个")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }

                    if entitlementManager.canShowInternalTestingUnlock {
                        Toggle(isOn: $entitlementManager.internalTestingProOverride) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("内测体验开关：临时解锁 Pro")
                                    .font(.subheadline)
                                Text("仅在 StoreKit 未返回正式商品的内测构建中可用")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .tint(.indigo)
                    }
                } header: {
                    Text("Pro 会员与进阶工具")
                } footer: {
                    Text("支持通过 iPhone 操作按钮、快捷指令或 Siri 触发「开始语音转写」，也可从苹果语音备忘录 / 文件直接分享导入。")
                }

                // Storage & summary
                Section {
                    HStack {
                        Label("已占用本地空间", systemImage: "internaldrive")
                        Spacer()
                        Text(ByteCountFormatter.string(fromByteCount: modelManager.totalStorageBytes, countStyle: .file))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    HStack {
                        Label("语音模型 / 修正大模型", systemImage: "cpu")
                        Spacer()
                        Text("\(modelManager.installedModelIDs.count) 语种 · \(modelManager.installedLLMModelIDs.count) LLM")
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("端侧引擎概览")
                }

                // Local LLM correction section
                Section {
                    Toggle("录音 / 导入结束后自动 AI 修正", isOn: $modelManager.autoCorrectionEnabled)

                    Picker("默认内置修正模式", selection: $modelManager.defaultCorrectionMode) {
                        ForEach(CorrectionMode.allCases) { mode in
                            Text(mode.titleZH).tag(mode)
                        }
                    }

                    ForEach(LLMModelCatalog.allModels) { spec in
                        LLMModelRowView(spec: spec, modelManager: modelManager) {
                            Task {
                                await correctionService.unloadModel()
                                modelManager.deleteLLMModel(spec)
                            }
                        }
                    }

                    if modelManager.hasAnyLLMInstalled {
                        Button(role: .none) {
                            Task { await correctionService.unloadModel() }
                        } label: {
                            Label("立即释放大模型显存/内存", systemImage: "memorychip")
                                .font(.subheadline)
                        }
                        .disabled(correctionService.isCorrecting || correctionService.isSummarizing)
                    }
                } header: {
                    Text("端侧本地修正大模型（llama.cpp）")
                } footer: {
                    Text("本地模型完全在 iPhone 端侧运行，支持同音字纠错、专有名词拼写、口语顺滑与摘要待办，不上传任何音频或文字。")
                }

                // ASR language models
                Section {
                    ForEach(filteredASRModels) { spec in
                        ASRModelRowView(spec: spec, modelManager: modelManager)
                            .swipeActions(edge: .trailing) {
                                if modelManager.installedModelIDs.contains(spec.id) {
                                    Button(role: .destructive) {
                                        modelManager.deleteModel(spec)
                                    } label: {
                                        Label("删除", systemImage: "trash")
                                    }
                                }
                            }
                    }
                } header: {
                    Text("语音识别语言包（TinyASR）")
                } footer: {
                    Text("首次下载任意语言包时会自动下载所需的 Silero VAD 语音活动检测与 TinyPar 智能分段组件。")
                }

                // Core ASR components
                Section {
                    ForEach(ModelCatalog.coreAssets) { asset in
                        CoreAssetRowView(asset: asset, modelManager: modelManager)
                    }
                } header: {
                    Text("语音核心组件")
                }

                // ASR tuning parameters
                Section {
                    Toggle("自动智能分段与标点 (TinyPar)", isOn: $modelManager.autoParagraphEnabled)

                    Stepper("束搜索宽度 (Beam): \(modelManager.beamWidth)", value: $modelManager.beamWidth, in: 1...8)

                    VStack(alignment: .leading, spacing: 6) {
                        Text("上下文偏置词（可选）")
                            .font(.subheadline.weight(.medium))
                        TextField("主题或人名，如：TinyScribe、Kubernetes", text: $modelManager.contextBiasTitle)
                            .textFieldStyle(.roundedBorder)
                        TextField("补充术语或背景词", text: $modelManager.contextBiasNotes)
                            .textFieldStyle(.roundedBorder)
                    }
                    .padding(.vertical, 4)
                } header: {
                    Text("语音识别参数")
                }
            }
            .searchable(text: $searchText, prompt: "搜索语言包，如 中文 / en / 日语")
            .navigationTitle("模型与设置")
            .sheet(isPresented: $showPaywall) {
                PaywallView(entitlementManager: entitlementManager)
            }
            .onAppear {
                modelManager.refreshInstalledState()
            }
        }
    }
}

private struct LLMModelRowView: View {
    let spec: LLMModelSpec
    let modelManager: ModelManager
    let onDelete: () -> Void

    private var isInstalled: Bool {
        modelManager.installedLLMModelIDs.contains(spec.id)
    }

    private var isActive: Bool {
        modelManager.activeLLMModel?.id == spec.id
    }

    private var state: ModelDownloadState {
        modelManager.downloadStates[spec.id] ?? .idle
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(spec.displayNameZH)
                            .font(.subheadline.weight(.semibold))
                        Text(spec.badgeZH)
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(
                                (spec.isRecommended ? Color.accentColor : Color.secondary).opacity(0.15),
                                in: Capsule()
                            )
                            .foregroundStyle(spec.isRecommended ? Color.accentColor : Color.secondary)
                    }
                    Text(spec.summaryZH)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("GGUF Q4_K_M · \(spec.formattedSize)")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }

                Spacer(minLength: 8)

                actionControl
            }

            if case .downloading(let pct) = state {
                HStack(spacing: 8) {
                    ProgressView(value: pct)
                    Text("\(Int((pct * 100).rounded()))%")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(width: 36, alignment: .trailing)
                }
            } else if case .failed(let msg) = state {
                Text(msg)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        }
        .padding(.vertical, 4)
        .swipeActions(edge: .trailing) {
            if isInstalled {
                Button(role: .destructive, action: onDelete) {
                    Label("删除", systemImage: "trash")
                }
            }
        }
    }

    @ViewBuilder
    private var actionControl: some View {
        switch state {
        case .downloading:
            Button("取消", role: .destructive) {
                modelManager.cancelDownload(id: spec.id)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        case .decompressing:
            ProgressView()
        case .idle, .failed:
            if isInstalled {
                if isActive {
                    Label("使用中", systemImage: "checkmark.circle.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.green)
                } else {
                    Button("启用") {
                        modelManager.selectedLLMModelID = spec.id
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            } else {
                Button {
                    modelManager.downloadLLMModel(spec)
                } label: {
                    Label("下载", systemImage: "arrow.down.circle")
                        .font(.subheadline.weight(.medium))
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
        }
    }
}

private struct ASRModelRowView: View {
    let spec: ASRModelSpec
    let modelManager: ModelManager

    private var isInstalled: Bool {
        modelManager.installedModelIDs.contains(spec.id)
    }

    private var state: ModelDownloadState {
        modelManager.downloadStates[spec.id] ?? .idle
    }

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text(spec.displayNameZH)
                    .font(.subheadline.weight(.medium))
                Text("\(spec.displayNameEN) · ~\(spec.approxSizeMB) MB")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if case .failed(let msg) = state {
                    Text(msg)
                        .font(.caption2)
                        .foregroundStyle(.red)
                }
            }

            Spacer()

            switch state {
            case .downloading(let pct):
                HStack(spacing: 6) {
                    ProgressView(value: pct).frame(width: 56)
                    Button {
                        modelManager.cancelDownload(id: spec.id)
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            case .decompressing:
                ProgressView()
            case .idle, .failed:
                if isInstalled {
                    Label("已安装", systemImage: "checkmark.circle.fill")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.green)
                } else {
                    Button {
                        modelManager.downloadModel(spec)
                    } label: {
                        Label("下载", systemImage: "arrow.down.circle")
                            .font(.subheadline.weight(.medium))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
        }
        .padding(.vertical, 2)
    }
}

private struct CoreAssetRowView: View {
    let asset: CoreAssetSpec
    let modelManager: ModelManager

    private var isInstalled: Bool {
        modelManager.installedCoreIDs.contains(asset.id)
    }

    private var state: ModelDownloadState {
        modelManager.downloadStates[asset.id] ?? .idle
    }

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text(asset.displayNameZH)
                    .font(.subheadline.weight(.medium))
                Text("\(asset.displayNameEN) · ~\(String(format: "%.2f", asset.approxSizeMB)) MB")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            switch state {
            case .downloading(let pct):
                ProgressView(value: pct).frame(width: 56)
            case .decompressing:
                ProgressView()
            case .idle, .failed:
                if isInstalled {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                } else {
                    Button("下载") {
                        modelManager.downloadCoreAsset(asset)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
        }
    }
}
