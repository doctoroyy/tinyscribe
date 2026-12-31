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

    private var llmStorageBytes: Int64 {
        LLMModelCatalog.allModels.reduce(0) { sum, spec in
            let url = modelManager.llmModelURL(for: spec)
            let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
            return sum + ((attrs?[.size] as? Int64) ?? 0)
        }
    }

    private var asrStorageBytes: Int64 {
        max(0, modelManager.totalStorageBytes - llmStorageBytes)
    }

    var body: some View {
        NavigationStack {
            List {
                // Storage & Engine Visual Overview Card
                Section {
                    storageOverviewRow
                        .listRowInsets(EdgeInsets(top: 14, leading: 16, bottom: 14, trailing: 16))
                        .listRowBackground(TSTheme.surface)
                } header: {
                    Text("端侧引擎与存储概览")
                }

                // Pro Membership & Power-user Tools
                Section {
                    Button {
                        showPaywall = true
                    } label: {
                        HStack(spacing: 12) {
                            ZStack {
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(entitlementManager.isPro ? AnyShapeStyle(TSTheme.privacyGreen.opacity(0.16)) : AnyShapeStyle(TSTheme.aiGradient))
                                    .frame(width: 42, height: 42)
                                Image(systemName: entitlementManager.isPro ? "checkmark.seal.fill" : "crown.fill")
                                    .font(.title3)
                                    .foregroundStyle(entitlementManager.isPro ? TSTheme.privacyGreen : .white)
                            }

                            VStack(alignment: .leading, spacing: 3) {
                                Text(entitlementManager.isPro ? "声记 TinyScribe Pro 已解锁" : "升级声记 Pro · 一次买断")
                                    .font(.subheadline.weight(.bold))
                                    .foregroundStyle(TSTheme.inkPrimary)
                                Text(
                                    entitlementManager.isPro
                                        ? "已畅享无限本地 AI 修正、自定义词库/提示词、SRT/JSON 与批量导入"
                                        : "今日免费 AI 修正剩余 \(entitlementManager.remainingFreeCorrectionsToday)/\(entitlementManager.quotaTracker.dailyLimit) 次"
                                )
                                .font(.caption)
                                .foregroundStyle(TSTheme.inkSecondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(TSTheme.inkTertiary)
                        }
                        .padding(.vertical, 4)
                    }
                    .listRowBackground(TSTheme.surface)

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
                                .foregroundStyle(TSTheme.inkPrimary)
                            Spacer()
                            TSBadge(text: "\(vocabularyStore.activeEntries.count) 条", tint: TSTheme.aiIndigo)
                        }
                    }
                    .listRowBackground(TSTheme.surface)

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
                                .foregroundStyle(TSTheme.inkPrimary)
                            Spacer()
                            TSBadge(text: "\(promptStore.prompts.count) 个", tint: TSTheme.aiViolet)
                        }
                    }
                    .listRowBackground(TSTheme.surface)

                    if entitlementManager.canShowInternalTestingUnlock {
                        Toggle(isOn: $entitlementManager.internalTestingProOverride) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("内测体验开关：临时解锁 Pro")
                                    .font(.subheadline.weight(.medium))
                                Text("仅在 StoreKit 未返回正式商品的内测构建中可用")
                                    .font(.caption2)
                                    .foregroundStyle(TSTheme.inkSecondary)
                            }
                        }
                        .tint(TSTheme.aiIndigo)
                        .listRowBackground(TSTheme.surface)
                    }
                } header: {
                    Text("Pro 会员与进阶工具")
                } footer: {
                    Text("支持通过 iPhone 操作按钮、快捷指令或 Siri 触发「开始语音转写」，也可从苹果语音备忘录 / 文件直接分享导入。")
                }

                // Local LLM Correction Section
                Section {
                    Toggle("录音 / 导入结束后自动 AI 修正", isOn: $modelManager.autoCorrectionEnabled)
                        .tint(TSTheme.aiIndigo)
                        .listRowBackground(TSTheme.surface)

                    Picker("默认内置修正模式", selection: $modelManager.defaultCorrectionMode) {
                        ForEach(CorrectionMode.allCases) { mode in
                            Text(mode.titleZH).tag(mode)
                        }
                    }
                    .listRowBackground(TSTheme.surface)

                    ForEach(LLMModelCatalog.allModels) { spec in
                        LLMModelRowView(spec: spec, modelManager: modelManager) {
                            Task {
                                await correctionService.unloadModel()
                                modelManager.deleteLLMModel(spec)
                            }
                        }
                        .listRowBackground(TSTheme.surface)
                    }

                    if modelManager.hasAnyLLMInstalled {
                        Button {
                            Task { await correctionService.unloadModel() }
                        } label: {
                            HStack {
                                Label("立即释放大模型显存/内存", systemImage: "memorychip")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(TSTheme.aiIndigo)
                                Spacer()
                            }
                        }
                        .disabled(correctionService.isCorrecting || correctionService.isSummarizing)
                        .listRowBackground(TSTheme.surface)
                    }
                } header: {
                    Text("端侧本地修正大模型（llama.cpp）")
                } footer: {
                    Text("本地模型完全在 iPhone 端侧运行，支持同音字纠错、专有名词拼写、口语顺滑与摘要待办，不上传任何音频或文字。")
                }

                // ASR Language Models (preserving native swipe-to-delete)
                Section {
                    ForEach(filteredASRModels) { spec in
                        ASRModelRowView(spec: spec, modelManager: modelManager)
                            .listRowBackground(TSTheme.surface)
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
                    Text("左滑已安装的语言包可删除释放空间；首次下载会自动配套 Silero VAD 与 TinyPar 分段组件。")
                }

                // Core ASR Components
                Section {
                    ForEach(ModelCatalog.coreAssets) { asset in
                        CoreAssetRowView(asset: asset, modelManager: modelManager)
                            .listRowBackground(TSTheme.surface)
                    }
                } header: {
                    Text("语音核心组件")
                }

                // ASR Tuning Parameters
                Section {
                    Toggle("自动智能分段与标点 (TinyPar)", isOn: $modelManager.autoParagraphEnabled)
                        .tint(TSTheme.aiIndigo)
                        .listRowBackground(TSTheme.surface)

                    Stepper("束搜索宽度 (Beam): \(modelManager.beamWidth)", value: $modelManager.beamWidth, in: 1...8)
                        .listRowBackground(TSTheme.surface)

                    VStack(alignment: .leading, spacing: 6) {
                        Text("上下文偏置词（可选）")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(TSTheme.inkPrimary)
                        TextField("主题或人名，如：TinyScribe、Kubernetes", text: $modelManager.contextBiasTitle)
                            .textFieldStyle(.roundedBorder)
                        TextField("补充术语或背景词", text: $modelManager.contextBiasNotes)
                            .textFieldStyle(.roundedBorder)
                    }
                    .padding(.vertical, 4)
                    .listRowBackground(TSTheme.surface)
                } header: {
                    Text("语音识别参数")
                }

                // Bottom breathing room for floating dock
                Section {
                    Color.clear.frame(height: 70)
                        .listRowBackground(Color.clear)
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(TSTheme.canvas.ignoresSafeArea())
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

    private var storageOverviewRow: some View {
        let total = max(1, modelManager.totalStorageBytes)
        let asrFrac = Double(asrStorageBytes) / Double(total)
        let llmFrac = Double(llmStorageBytes) / Double(total)

        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("本地模型占用")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(TSTheme.inkSecondary)
                    Text(ByteCountFormatter.string(fromByteCount: modelManager.totalStorageBytes, countStyle: .file))
                        .font(.system(size: 24, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(TSTheme.inkPrimary)
                }
                Spacer()
                HStack(spacing: 6) {
                    TSBadge(text: "\(modelManager.installedModelIDs.count) 语种", systemImage: "waveform", tint: TSTheme.privacyGreen)
                    TSBadge(text: "\(modelManager.installedLLMModelIDs.count) LLM", systemImage: "sparkles", tint: TSTheme.aiIndigo)
                }
            }

            GeometryReader { geo in
                HStack(spacing: 3) {
                    if modelManager.totalStorageBytes == 0 {
                        Capsule().fill(TSTheme.surfaceSecondary)
                    } else {
                        if asrStorageBytes > 0 {
                            Capsule()
                                .fill(TSTheme.privacyGreen)
                                .frame(width: max(8, geo.size.width * asrFrac))
                        }
                        if llmStorageBytes > 0 {
                            Capsule()
                                .fill(TSTheme.aiGradient)
                                .frame(width: max(8, geo.size.width * llmFrac))
                        }
                        Spacer(minLength: 0)
                    }
                }
            }
            .frame(height: 8)

            HStack(spacing: 14) {
                HStack(spacing: 5) {
                    Circle().fill(TSTheme.privacyGreen).frame(width: 7, height: 7)
                    Text("语音识别 \(ByteCountFormatter.string(fromByteCount: asrStorageBytes, countStyle: .file))")
                }
                HStack(spacing: 5) {
                    Circle().fill(TSTheme.aiIndigo).frame(width: 7, height: 7)
                    Text("本地大模型 \(ByteCountFormatter.string(fromByteCount: llmStorageBytes, countStyle: .file))")
                }
            }
            .font(.caption2.monospacedDigit())
            .foregroundStyle(TSTheme.inkSecondary)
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
                            .foregroundStyle(TSTheme.inkPrimary)
                        TSBadge(
                            text: spec.badgeZH,
                            tint: spec.isRecommended ? TSTheme.aiIndigo : TSTheme.inkSecondary
                        )
                    }
                    Text(spec.summaryZH)
                        .font(.caption)
                        .foregroundStyle(TSTheme.inkSecondary)
                    Text("GGUF Q4_K_M · \(spec.formattedSize)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(TSTheme.inkTertiary)
                }

                Spacer()

                switch state {
                case .downloading(let pct):
                    VStack(alignment: .trailing, spacing: 4) {
                        ProgressView(value: pct)
                            .tint(TSTheme.aiIndigo)
                            .frame(width: 68)
                        HStack(spacing: 6) {
                            Text("\(Int((pct * 100).rounded()))%")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(TSTheme.inkSecondary)
                            Button("取消") {
                                modelManager.cancelDownload(id: spec.id)
                            }
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(TSTheme.recordRed)
                        }
                    }
                case .decompressing:
                    HStack(spacing: 4) {
                        ProgressView().scaleEffect(0.8)
                        Text("校验中")
                            .font(.caption2)
                            .foregroundStyle(TSTheme.inkSecondary)
                    }
                case .failed(let msg):
                    VStack(alignment: .trailing, spacing: 4) {
                        Button("重试") {
                            modelManager.downloadLLMModel(spec)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(TSTheme.aiIndigo)
                        .controlSize(.small)
                        Text(msg)
                            .font(.caption2)
                            .foregroundStyle(TSTheme.recordRed)
                            .lineLimit(2)
                    }
                case .idle:
                    if isInstalled {
                        VStack(alignment: .trailing, spacing: 6) {
                            if isActive {
                                TSBadge(text: "使用中", systemImage: "checkmark.circle.fill", tint: TSTheme.privacyGreen)
                            } else {
                                Button("设为默认") {
                                    modelManager.selectedLLMModelID = spec.id
                                }
                                .buttonStyle(.bordered)
                                .tint(TSTheme.aiIndigo)
                                .controlSize(.mini)
                            }
                            Button(role: .destructive) {
                                onDelete()
                            } label: {
                                Label("删除", systemImage: "trash")
                                    .font(.caption2)
                            }
                            .buttonStyle(.borderless)
                        }
                    } else {
                        Button {
                            modelManager.downloadLLMModel(spec)
                        } label: {
                            Label("下载", systemImage: "arrow.down.circle.fill")
                                .font(.caption.weight(.semibold))
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(TSTheme.aiIndigo)
                        .controlSize(.small)
                    }
                }
            }
        }
        .padding(.vertical, 4)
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
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(spec.displayNameZH)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(TSTheme.inkPrimary)
                    if spec.isRecommended {
                        TSBadge(text: "推荐", tint: TSTheme.aiIndigo)
                    }
                }
                Text("\(spec.displayNameEN) · 约 \(spec.approxSizeMB) MB")
                    .font(.caption)
                    .foregroundStyle(TSTheme.inkSecondary)
            }

            Spacer()

            switch state {
            case .downloading(let pct):
                VStack(alignment: .trailing, spacing: 4) {
                    ProgressView(value: pct)
                        .tint(TSTheme.aiIndigo)
                        .frame(width: 64)
                    HStack(spacing: 6) {
                        Text("\(Int((pct * 100).rounded()))%")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(TSTheme.inkSecondary)
                        Button("取消") {
                            modelManager.cancelDownload(id: spec.id)
                        }
                        .font(.caption2)
                        .foregroundStyle(TSTheme.recordRed)
                    }
                }
            case .decompressing:
                HStack(spacing: 4) {
                    ProgressView().scaleEffect(0.8)
                    Text("解压中")
                        .font(.caption2)
                        .foregroundStyle(TSTheme.inkSecondary)
                }
            case .failed(let msg):
                VStack(alignment: .trailing, spacing: 2) {
                    Button("重试") {
                        modelManager.downloadModel(spec)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(TSTheme.aiIndigo)
                    .controlSize(.small)
                    Text(msg)
                        .font(.caption2)
                        .foregroundStyle(TSTheme.recordRed)
                        .lineLimit(1)
                }
            case .idle:
                if isInstalled {
                    TSBadge(text: "已安装", systemImage: "checkmark.circle.fill", tint: TSTheme.privacyGreen)
                } else {
                    Button {
                        modelManager.downloadModel(spec)
                    } label: {
                        Label("下载", systemImage: "arrow.down.circle")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.bordered)
                    .tint(TSTheme.aiIndigo)
                    .controlSize(.small)
                }
            }
        }
        .padding(.vertical, 3)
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
                    .foregroundStyle(TSTheme.inkPrimary)
                Text("\(asset.displayNameEN) · ~\(String(format: "%.2f", asset.approxSizeMB)) MB")
                    .font(.caption)
                    .foregroundStyle(TSTheme.inkSecondary)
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
                        .foregroundStyle(TSTheme.privacyGreen)
                } else {
                    Button("下载") {
                        modelManager.downloadCoreAsset(asset)
                    }
                    .buttonStyle(.bordered)
                    .tint(TSTheme.aiIndigo)
                    .controlSize(.small)
                }
            }
        }
    }
}
