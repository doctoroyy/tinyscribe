import SwiftUI

struct ModelsView: View {
    @Bindable var modelManager: ModelManager
    let correctionService: TranscriptCorrectionService
    let vocabularyStore: CustomVocabularyStore
    let promptStore: CustomPromptStore
    @Bindable var entitlementManager: EntitlementManager

    @Environment(\.dismiss) private var dismiss
    @State private var showPaywall = false

    private var availableLanguages: [String] {
        let installed = modelManager.installedLanguages
        if installed.isEmpty {
            return ["zh", "en"]
        }
        if !installed.contains(modelManager.selectedLanguageCode) {
            return [modelManager.selectedLanguageCode] + installed
        }
        return installed
    }

    private var offlineEngineSummary: String {
        let langCount = modelManager.installedModelIDs.count
        let aiStatus = modelManager.hasAnyLLMInstalled ? "本地 AI 已就绪" : "本地 AI 未下载"
        return "已安装 \(langCount) 种语言 · \(aiStatus)"
    }

    private var appVersionText: String {
        let short = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.5.0"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        return "\(short) (\(build))"
    }

    var body: some View {
        NavigationStack {
            List {
                // 1. Pro Membership
                Section {
                    Button {
                        showPaywall = true
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: entitlementManager.isPro ? "checkmark.seal.fill" : "sparkles")
                                .font(.system(size: 18, weight: .semibold))
                                .foregroundStyle(TSTheme.aiIndigo)
                                .frame(width: 30, height: 30)
                                .background(TSTheme.aiIndigo.opacity(0.10), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

                            VStack(alignment: .leading, spacing: 2) {
                                Text(entitlementManager.isPro ? "声记 Pro 已解锁" : "升级声记 Pro · 一次买断")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(TSTheme.inkPrimary)
                                Text(
                                    entitlementManager.isPro
                                        ? "已畅享无限次本地 AI 修正、词库、提示词与专业导出"
                                        : "今日免费 AI 整理剩余 \(entitlementManager.remainingFreeCorrectionsToday)/\(entitlementManager.quotaTracker.dailyLimit) 次"
                                )
                                .font(.caption)
                                .foregroundStyle(TSTheme.inkSecondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(TSTheme.inkTertiary)
                        }
                        .padding(.vertical, 2)
                    }
                    .buttonStyle(.plain)
                }

                // 2. Transcription & Polishing
                Section("转写与润色") {
                    Picker("默认转写语言", selection: $modelManager.selectedLanguageCode) {
                        ForEach(availableLanguages, id: \.self) { code in
                            Text(ModelCatalog.languageLabel(for: code)).tag(code)
                        }
                    }

                    Toggle("录音 / 导入后自动 AI 修正", isOn: $modelManager.autoCorrectionEnabled)
                        .tint(TSTheme.aiIndigo)

                    Picker("默认修正风格", selection: $modelManager.defaultCorrectionMode) {
                        ForEach(CorrectionMode.allCases) { mode in
                            Text(mode.titleZH).tag(mode)
                        }
                    }
                }

                // 3. Personalization
                Section("个性化") {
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
                            Text("\(vocabularyStore.activeEntries.count) 条")
                                .font(.subheadline.monospacedDigit())
                                .foregroundStyle(TSTheme.inkTertiary)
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
                                .foregroundStyle(TSTheme.inkPrimary)
                            Spacer()
                            Text("\(promptStore.prompts.count) 个")
                                .font(.subheadline.monospacedDigit())
                                .foregroundStyle(TSTheme.inkTertiary)
                        }
                    }
                }

                // 4. Offline Engine & Storage (Level-2 Page)
                Section {
                    NavigationLink {
                        OfflineModelsStorageView(
                            modelManager: modelManager,
                            correctionService: correctionService
                        )
                    } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Label("离线模型与存储", systemImage: "internaldrive")
                                .foregroundStyle(TSTheme.inkPrimary)
                            Text(offlineEngineSummary)
                                .font(.caption)
                                .foregroundStyle(TSTheme.inkSecondary)
                                .padding(.leading, 28)
                        }
                        .padding(.vertical, 2)
                    }
                } header: {
                    Text("离线引擎")
                } footer: {
                    Text("支持通过 iPhone 操作按钮、快捷指令或 Siri 开始录音，也可从语音备忘录或文件直接分享导入。")
                }

                // 5. About & Privacy
                Section("关于声记") {
                    VStack(alignment: .leading, spacing: 4) {
                        Label("100% 端侧本地运行", systemImage: "lock.shield")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(TSTheme.inkPrimary)
                        Text("所有语音识别与大模型推理都在你的 iPhone 本机完成，音频与文字永不上传云端。")
                            .font(.caption)
                            .foregroundStyle(TSTheme.inkSecondary)
                            .lineSpacing(3)
                    }
                    .padding(.vertical, 2)

                    HStack {
                        Text("版本")
                            .foregroundStyle(TSTheme.inkPrimary)
                        Spacer()
                        Text(appVersionText)
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(TSTheme.inkTertiary)
                    }

                    if entitlementManager.canShowInternalTestingUnlock {
                        Toggle(isOn: $entitlementManager.internalTestingProOverride) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("内测体验开关：临时解锁 Pro")
                                    .font(.subheadline)
                                Text("仅在 StoreKit 未返回正式商品的内测构建中显示")
                                    .font(.caption2)
                                    .foregroundStyle(TSTheme.inkSecondary)
                            }
                        }
                        .tint(TSTheme.aiIndigo)
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                        .fontWeight(.medium)
                }
            }
            .sheet(isPresented: $showPaywall) {
                PaywallView(entitlementManager: entitlementManager)
            }
            .onAppear {
                modelManager.refreshInstalledState()
            }
        }
    }
}

// MARK: - Level-2: Offline Models & Storage

private struct OfflineModelsStorageView: View {
    @Bindable var modelManager: ModelManager
    let correctionService: TranscriptCorrectionService

    @State private var searchText = ""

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
        List {
            // Storage Overview
            Section("存储概览") {
                storageOverviewRow
            }

            // Local LLM Models
            Section {
                ForEach(LLMModelCatalog.allModels) { spec in
                    LLMModelRowView(spec: spec, modelManager: modelManager) {
                        Task {
                            await correctionService.unloadModel()
                            modelManager.deleteLLMModel(spec)
                        }
                    }
                }

                if modelManager.hasAnyLLMInstalled {
                    Button {
                        Task { await correctionService.unloadModel() }
                    } label: {
                        Label("立即释放大模型显存/内存", systemImage: "memorychip")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(TSTheme.aiIndigo)
                    }
                    .disabled(correctionService.isCorrecting || correctionService.isSummarizing)
                }
            } header: {
                Text("本地 AI 大模型")
            } footer: {
                Text("用于离线同音字纠错、口语润色与摘要待办提取。不用时可手动释放内存。")
            }

            // ASR Language Packs (native swipe-to-delete preserved)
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
                Text("语音识别语言包")
            } footer: {
                Text("左滑已安装的语言包可删除释放空间；首次下载会自动配套分段与语音检测组件。")
            }

            // Core Components
            Section("核心组件") {
                ForEach(ModelCatalog.coreAssets) { asset in
                    CoreAssetRowView(asset: asset, modelManager: modelManager)
                }
            }

            // Advanced ASR Parameters
            Section("高级识别参数") {
                Toggle("自动智能分段与标点 (TinyPar)", isOn: $modelManager.autoParagraphEnabled)
                    .tint(TSTheme.aiIndigo)

                Stepper("束搜索宽度 (Beam): \(modelManager.beamWidth)", value: $modelManager.beamWidth, in: 1...8)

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
            }
        }
        .listStyle(.insetGrouped)
        .searchable(text: $searchText, prompt: "搜索语言包，如 中文 / en / 日语")
        .navigationTitle("离线模型与存储")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            modelManager.refreshInstalledState()
        }
    }

    private var storageOverviewRow: some View {
        let total = max(1, modelManager.totalStorageBytes)
        let asrFrac = Double(asrStorageBytes) / Double(total)
        let llmFrac = Double(llmStorageBytes) / Double(total)

        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("已占用空间")
                    .font(.subheadline)
                    .foregroundStyle(TSTheme.inkSecondary)
                Spacer()
                Text(ByteCountFormatter.string(fromByteCount: modelManager.totalStorageBytes, countStyle: .file))
                    .font(.system(size: 18, weight: .semibold).monospacedDigit())
                    .foregroundStyle(TSTheme.inkPrimary)
            }

            GeometryReader { geo in
                HStack(spacing: 2) {
                    if modelManager.totalStorageBytes == 0 {
                        Capsule().fill(TSTheme.surfaceSecondary)
                    } else {
                        if asrStorageBytes > 0 {
                            Capsule()
                                .fill(TSTheme.inkSecondary)
                                .frame(width: max(6, geo.size.width * asrFrac))
                        }
                        if llmStorageBytes > 0 {
                            Capsule()
                                .fill(TSTheme.aiIndigo)
                                .frame(width: max(6, geo.size.width * llmFrac))
                        }
                        Spacer(minLength: 0)
                    }
                }
            }
            .frame(height: 6)

            HStack(spacing: 16) {
                HStack(spacing: 5) {
                    Circle().fill(TSTheme.inkSecondary).frame(width: 6, height: 6)
                    Text("语音识别 \(ByteCountFormatter.string(fromByteCount: asrStorageBytes, countStyle: .file))")
                }
                HStack(spacing: 5) {
                    Circle().fill(TSTheme.aiIndigo).frame(width: 6, height: 6)
                    Text("本地 AI \(ByteCountFormatter.string(fromByteCount: llmStorageBytes, countStyle: .file))")
                }
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(TSTheme.inkSecondary)
        }
        .padding(.vertical, 4)
    }
}

// MARK: - Model Rows

private struct LLMModelRowView: View {
    let spec: LLMModelSpec
    let modelManager: ModelManager
    let onDelete: () -> Void

    private var isInstalled: Bool {
        modelManager.installedLLMModelIDs.contains(spec.id)
    }

    private var isActive: Bool {
        isInstalled && modelManager.activeLLMModel?.id == spec.id
    }

    private var state: ModelDownloadState {
        modelManager.downloadStates[spec.id] ?? .idle
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(spec.displayNameZH)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(TSTheme.inkPrimary)
                        if spec.isRecommended {
                            Text("推荐")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(TSTheme.aiIndigo)
                        }
                        if isActive {
                            Text("当前默认")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(TSTheme.inkSecondary)
                        }
                    }
                    Text("约 \(spec.formattedSize)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(TSTheme.inkSecondary)
                    Text(spec.summaryZH)
                        .font(.caption)
                        .foregroundStyle(TSTheme.inkTertiary)
                }

                Spacer()

                switch state {
                case .downloading(let pct):
                    HStack(spacing: 6) {
                        Text("\(Int(pct * 100))%")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(TSTheme.aiIndigo)
                        Button {
                            modelManager.cancelDownload(id: spec.id)
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(TSTheme.inkTertiary)
                        }
                        .buttonStyle(.plain)
                    }
                case .decompressing:
                    ProgressView().controlSize(.small)
                case .failed:
                    Button("重试") {
                        modelManager.downloadLLMModel(spec)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                case .idle:
                    if isInstalled {
                        Menu {
                            if !isActive {
                                Button("设为默认模型") {
                                    modelManager.selectedLLMModelID = spec.id
                                }
                            }
                            Button("删除模型", role: .destructive) {
                                onDelete()
                            }
                        } label: {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(TSTheme.aiIndigo)
                        }
                    } else {
                        Button("下载") {
                            modelManager.downloadLLMModel(spec)
                        }
                        .buttonStyle(.bordered)
                        .tint(TSTheme.aiIndigo)
                        .controlSize(.small)
                    }
                }
            }

            if case .downloading(let pct) = state {
                ProgressView(value: pct)
                    .tint(TSTheme.aiIndigo)
            } else if case .failed(let msg) = state {
                Text("下载失败：\(msg)")
                    .font(.caption2)
                    .foregroundStyle(TSTheme.recordRed)
            }
        }
        .padding(.vertical, 3)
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
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(spec.displayNameZH)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(TSTheme.inkPrimary)
                    if spec.isRecommended {
                        Text("推荐")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(TSTheme.aiIndigo)
                    }
                }
                Text("\(spec.languages.joined(separator: ", ").uppercased()) · 约 \(String(format: "%.1f", spec.approxSizeMB)) MB")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(TSTheme.inkSecondary)

                if case .failed(let msg) = state {
                    Text("失败：\(msg)")
                        .font(.caption2)
                        .foregroundStyle(TSTheme.recordRed)
                }
            }

            Spacer()

            switch state {
            case .downloading(let pct):
                HStack(spacing: 6) {
                    ProgressView(value: pct)
                        .frame(width: 48)
                        .tint(TSTheme.aiIndigo)
                    Text("\(Int(pct * 100))%")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(TSTheme.inkSecondary)
                    Button {
                        modelManager.cancelDownload(id: spec.id)
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(TSTheme.inkTertiary)
                    }
                    .buttonStyle(.plain)
                }
            case .decompressing:
                HStack(spacing: 4) {
                    ProgressView().controlSize(.small)
                    Text("解压中")
                        .font(.caption2)
                        .foregroundStyle(TSTheme.inkSecondary)
                }
            case .failed:
                Button("重试") {
                    modelManager.downloadModel(spec)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            case .idle:
                if isInstalled {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(TSTheme.aiIndigo)
                } else {
                    Button("下载") {
                        modelManager.downloadModel(spec)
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
                Text("\(asset.displayNameEN) · 约 \(String(format: "%.2f", asset.approxSizeMB)) MB")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(TSTheme.inkSecondary)
            }
            Spacer()
            switch state {
            case .downloading(let pct):
                ProgressView(value: pct).frame(width: 56).tint(TSTheme.aiIndigo)
            case .decompressing:
                ProgressView().controlSize(.small)
            case .idle, .failed:
                if isInstalled {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(TSTheme.aiIndigo)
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
