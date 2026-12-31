import SwiftUI

struct ModelsView: View {
    @Bindable var modelManager: ModelManager
    let correctionService: TranscriptCorrectionService
    @State private var searchText = ""

    private var filteredASRModels: [ASRModelSpec] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if q.isEmpty { return ModelCatalog.allModels }
        return ModelCatalog.allModels.filter { spec in
            spec.displayNameZH.lowercased().contains(q)
                || spec.displayNameEN.lowercased().contains(q)
                || spec.id.lowercased().contains(q)
                || spec.languages.contains { $0.lowercased().contains(q) }
        }
    }

    var body: some View {
        NavigationStack {
            List {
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

                // On-device LLM models for ASR correction
                Section {
                    ForEach(LLMModelCatalog.allModels) { spec in
                        LLMModelRowView(
                            spec: spec,
                            modelManager: modelManager,
                            onDelete: {
                                Task {
                                    await correctionService.unloadModel()
                                    modelManager.deleteLLMModel(spec)
                                }
                            }
                        )
                    }

                    Toggle("录音/导入结束后自动 AI 修正", isOn: $modelManager.autoCorrectionEnabled)

                    Picker("默认修正模式", selection: $modelManager.defaultCorrectionMode) {
                        ForEach(CorrectionMode.allCases) { mode in
                            Text(mode.titleZH).tag(mode)
                        }
                    }

                    if modelManager.hasAnyLLMInstalled {
                        Button(role: .none) {
                            Task { await correctionService.unloadModel() }
                        } label: {
                            Label("立即释放大模型显存/内存", systemImage: "memorychip")
                                .font(.subheadline)
                        }
                    }
                } header: {
                    Text("本地修正大模型 (LLM · llama.cpp)")
                } footer: {
                    Text("完全离线运行于 Metal GPU，专门修正语音转写中的同音错别字、标点与口语停顿，不会回答或改写你的原意。")
                }

                // TinyASR language packs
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
                    Text("TinyASR 语音识别语言包（\(ModelCatalog.allModels.count) 个）")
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
