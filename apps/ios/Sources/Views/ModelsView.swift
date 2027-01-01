import SwiftUI

struct ModelsView: View {
    @Bindable var modelManager: ModelManager
    let correctionService: TranscriptCorrectionService
    let vocabularyStore: CustomVocabularyStore
    let promptStore: CustomPromptStore
    @Bindable var entitlementManager: EntitlementManager

    @Environment(\.dismiss) private var dismiss
    @State private var showPaywall = false
    @State private var showAdvancedOptions = false
    @AppStorage("tinyscribe.asr.preferAppleSpeech") private var preferAppleSpeech = true
    @State private var cloudConfig = CloudLLMSettingsStore.load()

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

    private var hasSpeechModelReady: Bool {
        !modelManager.installedModelIDs.isEmpty
    }

    private var speechStatusText: String {
        let count = modelManager.installedModelIDs.count
        if count == 0 {
            return "未下载"
        }
        return "已就绪（\(count) 种语言）"
    }

    private var aiStatusText: String {
        modelManager.hasAnyLLMInstalled ? "已就绪" : "未下载"
    }

    private var formattedTotalStorage: String {
        if modelManager.totalStorageBytes == 0 {
            return "0 MB"
        }
        return ByteCountFormatter.string(fromByteCount: modelManager.totalStorageBytes, countStyle: .file)
    }

    private var appVersionText: String {
        let short = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "2.0.0"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        return "\(short) (\(build))"
    }

    var body: some View {
        NavigationStack {
            List {
                // 1. Pro Membership
                Section {
                    Button {
                        TSHaptics.impact(.light)
                        showPaywall = true
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: entitlementManager.isPro ? "checkmark.seal.fill" : "sparkles")
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(TSTheme.record)
                                .frame(width: 34, height: 34)
                                .background(TSTheme.accentSoft, in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                            VStack(alignment: .leading, spacing: 2) {
                                Text(entitlementManager.isPro ? "声记 Pro 已解锁" : "升级声记 Pro · 一次买断")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(TSTheme.inkPrimary)
                                Text(
                                    entitlementManager.isPro
                                        ? "已畅享无限次本地 AI 整理、自定义词库与多格式导出"
                                        : "今日免费 AI 整理剩余 \(entitlementManager.remainingFreeCorrectionsToday)/\(entitlementManager.quotaTracker.dailyLimit) 次"
                                )
                                .font(.caption)
                                .foregroundStyle(TSTheme.inkSecondary)
                            }

                            Spacer(minLength: 8)

                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(TSTheme.inkTertiary)
                        }
                        .padding(.vertical, 4)
                    }
                    .buttonStyle(.plain)
                }
                .listRowBackground(TSTheme.surface)

                // 2. Offline Speech & AI Readiness (Consumer-First)
                Section {
                    NavigationLink {
                        OfflineModelsStorageView(
                            modelManager: modelManager,
                            correctionService: correctionService
                        )
                    } label: {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 8) {
                                Label("离线模型与存储", systemImage: "internaldrive")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(TSTheme.inkPrimary)
                                Spacer()
                                Text(formattedTotalStorage)
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(TSTheme.inkTertiary)
                            }

                            HStack(spacing: 14) {
                                readinessPill(
                                    title: "语音包",
                                    status: speechStatusText,
                                    isReady: hasSpeechModelReady
                                )
                                readinessPill(
                                    title: "AI 整理",
                                    status: aiStatusText,
                                    isReady: modelManager.hasAnyLLMInstalled
                                )
                            }
                        }
                        .padding(.vertical, 4)
                    }

                    Picker("默认录音语言", selection: $modelManager.selectedLanguageCode) {
                        ForEach(availableLanguages, id: \.self) { code in
                            Text(ModelCatalog.languageLabel(for: code)).tag(code)
                        }
                    }
                    .foregroundStyle(TSTheme.inkPrimary)

                    Toggle(isOn: $preferAppleSpeech) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("优先使用 Apple 高精度离线识别")
                                .font(.subheadline)
                                .foregroundStyle(TSTheme.inkPrimary)
                            Text("iOS 26+ 录完自动精转，中英混说更准确、免下载大语音包")
                                .font(.caption)
                                .foregroundStyle(TSTheme.inkSecondary)
                        }
                    }
                    .tint(TSTheme.record)
                } header: {
                    Text("离线语音与 AI 整理")
                } footer: {
                    Text("下载一次后即可断网使用，录音和 AI 整理全程都在手机本地完成。")
                }
                .listRowBackground(TSTheme.surface)

                // 3. Auto AI Polishing & Style Preferences
                Section {
                    Toggle("录音后自动 AI 整理", isOn: $modelManager.autoCorrectionEnabled)
                        .tint(TSTheme.record)
                        .foregroundStyle(TSTheme.inkPrimary)

                    Picker("常用整理风格", selection: $modelManager.defaultCorrectionMode) {
                        ForEach(CorrectionMode.allCases) { mode in
                            Text(mode.titleZH).tag(mode)
                        }
                    }
                    .foregroundStyle(TSTheme.inkPrimary)

                    Text(modelManager.defaultCorrectionMode.subtitleZH)
                        .font(.caption)
                        .foregroundStyle(TSTheme.inkSecondary)
                        .listRowSeparator(.hidden, edges: .top)

                    Picker("AI 整理提速引擎", selection: Bindable(correctionService).enginePreference) {
                        ForEach(AIEnginePreference.allCases) { pref in
                            Text(pref.titleZH).tag(pref)
                        }
                    }
                    .foregroundStyle(TSTheme.inkPrimary)

                    VStack(alignment: .leading, spacing: 4) {
                        Text(correctionService.enginePreference.subtitleZH)
                            .font(.caption)
                            .foregroundStyle(TSTheme.inkSecondary)
                        Text("Apple 端侧智能：\(AppleFoundationModelsEngine.availability().statusDescriptionZH)")
                            .font(.caption2)
                            .foregroundStyle(TSTheme.inkTertiary)
                    }
                    .listRowSeparator(.hidden, edges: .top)

                    NavigationLink {
                        CloudBYOKSettingsView(onSaved: {
                            cloudConfig = CloudLLMSettingsStore.load()
                        })
                    } label: {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("云端极速通道（自带 API Key）")
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(TSTheme.inkPrimary)
                                Text("可选配置 DeepSeek、阿里云百炼或 OpenAI，1–2 秒极速整理")
                                    .font(.caption)
                                    .foregroundStyle(TSTheme.inkSecondary)
                            }
                            Spacer()
                            Text(cloudConfig.isReady ? "已开启 · \(cloudConfig.provider.displayNameZH)" : "未开启")
                                .font(.caption)
                                .foregroundStyle(cloudConfig.isReady ? TSTheme.record : TSTheme.inkTertiary)
                        }
                        .padding(.vertical, 2)
                    }
                } header: {
                    Text("自动 AI 整理与风格偏好")
                } footer: {
                    Text("你也可以在每条记录的详情页里一键切换清爽口语、书面整理或会议纪要、待办清单等模板。")
                }
                .listRowBackground(TSTheme.surface)

                // 4. Custom Vocabulary & Templates (Plain Language)
                Section("自定义词库与常用人名") {
                    NavigationLink {
                        VocabularyAndPromptsView(
                            vocabularyStore: vocabularyStore,
                            promptStore: promptStore,
                            entitlementManager: entitlementManager,
                            initialTab: .vocabulary
                        )
                    } label: {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("常用人名与专有词")
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(TSTheme.inkPrimary)
                                Text("提前录入姓名、项目或行业词，转写更准确")
                                    .font(.caption)
                                    .foregroundStyle(TSTheme.inkSecondary)
                            }
                            Spacer()
                            Text("\(vocabularyStore.activeEntries.count) 条")
                                .font(.subheadline.monospacedDigit())
                                .foregroundStyle(TSTheme.inkTertiary)
                        }
                        .padding(.vertical, 2)
                    }

                    NavigationLink {
                        VocabularyAndPromptsView(
                            vocabularyStore: vocabularyStore,
                            promptStore: promptStore,
                            entitlementManager: entitlementManager,
                            initialTab: .prompts
                        )
                    } label: {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("微信消息、纪要与待办模板")
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(TSTheme.inkPrimary)
                                Text("自定义 AI 整理的语气、格式与输出结构")
                                    .font(.caption)
                                    .foregroundStyle(TSTheme.inkSecondary)
                            }
                            Spacer()
                            Text("\(promptStore.prompts.count) 个")
                                .font(.subheadline.monospacedDigit())
                                .foregroundStyle(TSTheme.inkTertiary)
                        }
                        .padding(.vertical, 2)
                    }
                }
                .listRowBackground(TSTheme.surface)

                // 5. Privacy & About + Collapsed Advanced Options
                Section("关于声记") {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "lock.shield")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(TSTheme.inkSecondary)
                            .padding(.top, 2)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("100% 手机本地离线运行")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(TSTheme.inkPrimary)
                            Text("所有录音、转写与 AI 整理都在你的 iPhone 上完成，永不上传任何服务器。")
                                .font(.caption)
                                .foregroundStyle(TSTheme.inkSecondary)
                                .lineSpacing(3)
                        }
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
                }
                .listRowBackground(TSTheme.surface)

                // 6. Advanced Options (Collapsed by default, zero geek jargon on main screen)
                Section {
                    DisclosureGroup("高级选项", isExpanded: $showAdvancedOptions) {
                        Toggle("自动智能分段与加标点", isOn: $modelManager.autoParagraphEnabled)
                            .tint(TSTheme.record)
                            .foregroundStyle(TSTheme.inkPrimary)

                        VStack(alignment: .leading, spacing: 4) {
                            Stepper("识别精细度：\(modelManager.beamWidth)", value: $modelManager.beamWidth, in: 1...8)
                                .foregroundStyle(TSTheme.inkPrimary)
                            Text("数值越高识别越细致，但速度略慢；日常使用保持默认即可。")
                                .font(.caption)
                                .foregroundStyle(TSTheme.inkSecondary)
                        }
                        .padding(.vertical, 2)

                        VStack(alignment: .leading, spacing: 6) {
                            Text("优先识别的背景词（可选）")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(TSTheme.inkPrimary)
                            TextField("例如：产品周会、客户姓名、项目代号", text: $modelManager.contextBiasTitle)
                                .textFieldStyle(.roundedBorder)
                            TextField("补充容易听错的专有名词", text: $modelManager.contextBiasNotes)
                                .textFieldStyle(.roundedBorder)
                        }
                        .padding(.vertical, 4)

                        if modelManager.hasAnyLLMInstalled {
                            Button {
                                TSHaptics.impact(.light)
                                Task { await correctionService.unloadModel() }
                            } label: {
                                Label("立即清理 AI 占用内存", systemImage: "memorychip")
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(TSTheme.record)
                            }
                            .disabled(correctionService.isCorrecting || correctionService.isSummarizing)
                        }

                        if entitlementManager.canShowInternalTestingUnlock {
                            Toggle(isOn: $entitlementManager.internalTestingProOverride) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("内测体验：临时解锁全部 Pro 功能")
                                        .font(.subheadline)
                                        .foregroundStyle(TSTheme.inkPrimary)
                                    Text("仅在内测安装包中可见")
                                        .font(.caption2)
                                        .foregroundStyle(TSTheme.inkSecondary)
                                }
                            }
                            .tint(TSTheme.record)
                        }
                    }
                    .tint(TSTheme.inkSecondary)
                } footer: {
                    Text("支持通过 iPhone 操作按钮、快捷指令或 Siri 一键开录，也可从语音备忘录直接分享导入。")
                }
                .listRowBackground(TSTheme.surface)
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(TSTheme.canvas.ignoresSafeArea())
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                        .fontWeight(.semibold)
                        .foregroundStyle(TSTheme.inkPrimary)
                }
            }
            .sheet(isPresented: $showPaywall) {
                PaywallView(entitlementManager: entitlementManager)
            }
            .onAppear {
                modelManager.refreshInstalledState()
                cloudConfig = CloudLLMSettingsStore.load()
            }
        }
    }

    private func readinessPill(title: String, status: String, isReady: Bool) -> some View {
        HStack(spacing: 5) {
            Circle()
                .fill(isReady ? TSTheme.inkSecondary : TSTheme.record)
                .frame(width: 6, height: 6)
            Text("\(title) · \(status)")
                .font(.caption)
                .foregroundStyle(isReady ? TSTheme.inkSecondary : TSTheme.record)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(isReady ? TSTheme.fill : TSTheme.accentSoft, in: Capsule())
    }
}

// MARK: - Level-2: Offline Models & Storage

private struct OfflineModelsStorageView: View {
    @Bindable var modelManager: ModelManager
    let correctionService: TranscriptCorrectionService

    @State private var searchText = ""
    @State private var showCoreAssets = false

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
            // 1. Storage Overview
            Section("已占空间") {
                storageOverviewRow
            }
            .listRowBackground(TSTheme.surface)

            // 2. ASR Language Packs FIRST (essential for first-time recording)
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
                Text("离线语音识别包（录音必需）")
            } footer: {
                Text("下载对应语言后即可离线录音转文字；左滑已下载的语言包可删除释放空间。")
            }
            .listRowBackground(TSTheme.surface)

            // 3. Local AI Polishing Models SECOND
            Section {
                ForEach(LLMModelCatalog.allModels) { spec in
                    LLMModelRowView(spec: spec, modelManager: modelManager) {
                        Task {
                            await correctionService.unloadModel()
                            modelManager.deleteLLMModel(spec)
                        }
                    }
                }
            } header: {
                Text("本地 AI 整理模型（可选增强）")
            } footer: {
                Text("用于自动修正错别字、去除口癖并生成摘要待办。无需联网，首次下载后永久可用。")
            }
            .listRowBackground(TSTheme.surface)

            // 4. Auxiliary Components (Collapsed by default, plain Chinese names)
            Section {
                DisclosureGroup("底层辅助组件（自动管理）", isExpanded: $showCoreAssets) {
                    ForEach(ModelCatalog.coreAssets) { asset in
                        CoreAssetRowView(asset: asset, modelManager: modelManager)
                    }
                }
                .tint(TSTheme.inkSecondary)
            } footer: {
                Text("首次下载语音包时会自动配套安装，通常无需手动操作。")
            }
            .listRowBackground(TSTheme.surface)
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(TSTheme.canvas.ignoresSafeArea())
        .searchable(text: $searchText, prompt: "搜索语言，如 中文、英语、日语")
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
                Text("离线模型总占用")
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
                        Capsule().fill(TSTheme.fill)
                    } else {
                        if asrStorageBytes > 0 {
                            Capsule()
                                .fill(TSTheme.inkPrimary)
                                .frame(width: max(6, geo.size.width * asrFrac))
                        }
                        if llmStorageBytes > 0 {
                            Capsule()
                                .fill(TSTheme.record)
                                .frame(width: max(6, geo.size.width * llmFrac))
                        }
                        Spacer(minLength: 0)
                    }
                }
            }
            .frame(height: 6)

            HStack(spacing: 16) {
                HStack(spacing: 5) {
                    Circle().fill(TSTheme.inkPrimary).frame(width: 6, height: 6)
                    Text("语音包 \(ByteCountFormatter.string(fromByteCount: asrStorageBytes, countStyle: .file))")
                }
                HStack(spacing: 5) {
                    Circle().fill(TSTheme.record).frame(width: 6, height: 6)
                    Text("AI 整理 \(ByteCountFormatter.string(fromByteCount: llmStorageBytes, countStyle: .file))")
                }
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(TSTheme.inkSecondary)
        }
        .padding(.vertical, 4)
    }
}

// MARK: - Model Rows (Consumer-Friendly Copy)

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
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(spec.displayNameZH)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(TSTheme.inkPrimary)
                        if spec.isRecommended {
                            Text("推荐")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(TSTheme.record)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(TSTheme.accentSoft, in: Capsule())
                        }
                    }
                    Text("约 \(String(format: "%.1f", spec.approxSizeMB)) MB · 支持离线转写")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(TSTheme.inkSecondary)
                }

                Spacer()

                switch state {
                case .downloading(let pct):
                    HStack(spacing: 6) {
                        Text("\(Int(pct * 100))%")
                            .font(.caption.weight(.medium).monospacedDigit())
                            .foregroundStyle(TSTheme.record)
                        Button {
                            modelManager.cancelDownload(id: spec.id)
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(TSTheme.inkTertiary)
                        }
                        .buttonStyle(.plain)
                    }
                case .decompressing:
                    HStack(spacing: 5) {
                        ProgressView().controlSize(.small)
                        Text("准备中")
                            .font(.caption)
                            .foregroundStyle(TSTheme.inkSecondary)
                    }
                case .failed:
                    Button("重试") {
                        modelManager.downloadModel(spec)
                    }
                    .buttonStyle(.bordered)
                    .tint(TSTheme.record)
                    .controlSize(.small)
                case .idle:
                    if isInstalled {
                        Menu {
                            Button("删除语音包", role: .destructive) {
                                modelManager.deleteModel(spec)
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "checkmark.circle.fill")
                                Text("已就绪")
                            }
                            .font(.caption.weight(.medium))
                            .foregroundStyle(TSTheme.inkSecondary)
                        }
                    } else {
                        Button("下载") {
                            TSHaptics.impact(.light)
                            modelManager.downloadModel(spec)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(TSTheme.record)
                        .controlSize(.small)
                    }
                }
            }

            if case .downloading(let pct) = state {
                let downloadedMB = spec.approxSizeMB * pct
                VStack(alignment: .leading, spacing: 4) {
                    ProgressView(value: pct)
                        .tint(TSTheme.record)
                    Text("已下载 \(String(format: "%.1f", downloadedMB)) / \(String(format: "%.1f", spec.approxSizeMB)) MB · 完成后即可离线录音")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(TSTheme.inkSecondary)
                }
            } else if case .failed(let msg) = state {
                Text("下载失败：\(msg)")
                    .font(.caption2)
                    .foregroundStyle(TSTheme.destructive)
            }
        }
        .padding(.vertical, 3)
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
        isInstalled && modelManager.activeLLMModel?.id == spec.id
    }

    private var state: ModelDownloadState {
        modelManager.downloadStates[spec.id] ?? .idle
    }

    private var friendlyTitle: String {
        switch spec.id {
        case "qwen2.5-1.5b-instruct-q4_k_m":
            return "均衡推荐版"
        case "qwen2.5-0.5b-instruct-q4_k_m":
            return "极速轻量版"
        case "qwen3-1.7b-q4_k_m":
            return "高精书面版"
        default:
            return spec.displayNameZH
        }
    }

    private var friendlySummary: String {
        switch spec.id {
        case "qwen2.5-1.5b-instruct-q4_k_m":
            return "速度与准确度最均衡，日常纠错、润色与摘要首选。"
        case "qwen2.5-0.5b-instruct-q4_k_m":
            return "体积最小、出字最快，适合老款机型或短语音随手记。"
        case "qwen3-1.7b-q4_k_m":
            return "理解力更强，适合长会议整理、书面润色与重点提炼。"
        default:
            return spec.summaryZH
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(friendlyTitle)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(TSTheme.inkPrimary)
                        if spec.isRecommended {
                            Text("推荐")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(TSTheme.record)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(TSTheme.accentSoft, in: Capsule())
                        }
                        if isActive {
                            Text("当前使用")
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(TSTheme.inkSecondary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(TSTheme.fill, in: Capsule())
                        }
                    }
                    Text("约 \(spec.formattedSize)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(TSTheme.inkSecondary)
                    Text(friendlySummary)
                        .font(.caption)
                        .foregroundStyle(TSTheme.inkSecondary)
                        .lineSpacing(2)
                }

                Spacer()

                switch state {
                case .downloading(let pct):
                    HStack(spacing: 6) {
                        Text("\(Int(pct * 100))%")
                            .font(.caption.weight(.medium).monospacedDigit())
                            .foregroundStyle(TSTheme.record)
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
                    .tint(TSTheme.record)
                    .controlSize(.small)
                case .idle:
                    if isInstalled {
                        Menu {
                            if !isActive {
                                Button("设为默认整理模型") {
                                    modelManager.selectedLLMModelID = spec.id
                                }
                            }
                            Button("删除模型", role: .destructive) {
                                onDelete()
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "checkmark.circle.fill")
                                Text("已就绪")
                            }
                            .font(.caption.weight(.medium))
                            .foregroundStyle(TSTheme.inkSecondary)
                        }
                    } else {
                        Button("下载") {
                            TSHaptics.impact(.light)
                            modelManager.downloadLLMModel(spec)
                        }
                        .buttonStyle(.bordered)
                        .tint(TSTheme.record)
                        .controlSize(.small)
                    }
                }
            }

            if case .downloading(let pct) = state {
                let downloadedBytes = Int64(Double(spec.expectedSizeBytes) * pct)
                let downloadedStr = ByteCountFormatter.string(fromByteCount: downloadedBytes, countStyle: .file)
                VStack(alignment: .leading, spacing: 4) {
                    ProgressView(value: pct)
                        .tint(TSTheme.record)
                    Text("已下载 \(downloadedStr) / \(spec.formattedSize)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(TSTheme.inkSecondary)
                }
            } else if case .failed(let msg) = state {
                Text("下载失败：\(msg)")
                    .font(.caption2)
                    .foregroundStyle(TSTheme.destructive)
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

    private var friendlyName: String {
        switch asset.id {
        case "silero_vad":
            return "人声起止检测"
        case "tinypar":
            return "自动分段与标点"
        case "tinylid":
            return "多语种自动识别"
        default:
            return asset.displayNameZH
        }
    }

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(friendlyName)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(TSTheme.inkPrimary)
                Text("约 \(String(format: "%.2f", asset.approxSizeMB)) MB")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(TSTheme.inkSecondary)
            }
            Spacer()
            switch state {
            case .downloading(let pct):
                ProgressView(value: pct).frame(width: 56).tint(TSTheme.record)
            case .decompressing:
                ProgressView().controlSize(.small)
            case .idle, .failed:
                if isInstalled {
                    Text("已安装")
                        .font(.caption)
                        .foregroundStyle(TSTheme.inkSecondary)
                } else {
                    Button("下载") {
                        modelManager.downloadCoreAsset(asset)
                    }
                    .buttonStyle(.bordered)
                    .tint(TSTheme.record)
                    .controlSize(.small)
                }
            }
        }
    }
}


// MARK: - Level-2: Optional BYOK Cloud Acceleration

private struct CloudBYOKSettingsView: View {
    let onSaved: () -> Void

    @State private var config: CloudLLMConfiguration = CloudLLMSettingsStore.load()
    @State private var isTesting = false
    @State private var testStatusMessage: String?
    @State private var testSucceeded = false

    private let cloudEngine = OpenAICompatibleLLMEngine()

    var body: some View {
        List {
            Section {
                Toggle("开启云端极速通道", isOn: $config.isEnabled)
                    .tint(TSTheme.record)
                    .foregroundStyle(TSTheme.inkPrimary)
            } footer: {
                Text("默认关闭。开启后，仅在触发 AI 整理或摘要时将转写文本发送给你填写的服务商；断网或接口报错时自动回退本地模型。")
            }
            .listRowBackground(TSTheme.surface)

            Section("服务商与模型") {
                Picker("快捷预设", selection: $config.provider) {
                    ForEach(CloudLLMProviderPreset.allCases) { preset in
                        Text(preset.displayNameZH).tag(preset)
                    }
                }
                .foregroundStyle(TSTheme.inkPrimary)
                .onChange(of: config.provider) { _, newProvider in
                    if newProvider != .custom {
                        config.baseURL = newProvider.defaultBaseURL
                        config.modelName = newProvider.defaultModelName
                    }
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("接口地址（Base URL）")
                        .font(.caption)
                        .foregroundStyle(TSTheme.inkSecondary)
                    TextField("https://api.deepseek.com/v1", text: $config.baseURL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .font(.subheadline)
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("模型名称")
                        .font(.caption)
                        .foregroundStyle(TSTheme.inkSecondary)
                    TextField("deepseek-chat", text: $config.modelName)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.subheadline)
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("API Key（安全保存在系统钥匙串）")
                        .font(.caption)
                        .foregroundStyle(TSTheme.inkSecondary)
                    SecureField("sk-...", text: $config.apiKey)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.subheadline)
                }
            }
            .listRowBackground(TSTheme.surface)

            Section {
                Button {
                    saveConfig()
                    runConnectionTest()
                } label: {
                    HStack {
                        if isTesting {
                            ProgressView()
                                .controlSize(.small)
                            Text("正在测试连接…")
                        } else {
                            Label("保存并测试连接", systemImage: "bolt.horizontal.circle")
                        }
                        Spacer()
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(TSTheme.record)
                }
                .disabled(isTesting || config.apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                if let testStatusMessage {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: testSucceeded ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                            .foregroundStyle(testSucceeded ? .green : TSTheme.record)
                        Text(testStatusMessage)
                            .font(.caption)
                            .foregroundStyle(TSTheme.inkSecondary)
                    }
                }
            }
            .listRowBackground(TSTheme.surface)
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(TSTheme.canvas.ignoresSafeArea())
        .navigationTitle("云端极速通道")
        .navigationBarTitleDisplayMode(.inline)
        .onDisappear {
            saveConfig()
        }
    }

    private func saveConfig() {
        CloudLLMSettingsStore.save(config)
        onSaved()
    }

    private func runConnectionTest() {
        isTesting = true
        testStatusMessage = nil
        let snapshot = config
        Task {
            do {
                let result = try await cloudEngine.testConnection(config: snapshot)
                await MainActor.run {
                    isTesting = false
                    testSucceeded = true
                    testStatusMessage = "连接成功（耗时 \(result.latencyMs) ms）：\(result.reply)"
                }
            } catch {
                await MainActor.run {
                    isTesting = false
                    testSucceeded = false
                    testStatusMessage = error.localizedDescription
                }
            }
        }
    }
}
