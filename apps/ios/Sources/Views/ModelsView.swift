import SwiftUI

struct ModelsView: View {
    @Bindable var modelManager: ModelManager
    @State private var searchText = ""

    private var recommendedModels: [ASRModelSpec] {
        filterModels(ModelCatalog.allModels.filter(\.isRecommended))
    }

    private var otherModels: [ASRModelSpec] {
        filterModels(ModelCatalog.allModels.filter { !$0.isRecommended })
    }

    var body: some View {
        NavigationStack {
            List {
                // Storage & Engine Info
                Section {
                    HStack {
                        Label("已占用本地空间", systemImage: "internaldrive")
                        Spacer()
                        Text(ByteCountFormatter.string(fromByteCount: modelManager.totalStorageBytes, countStyle: .file))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    HStack {
                        Label("TinyASR 推理引擎", systemImage: "cpu")
                        Spacer()
                        Text("C ABI v\(TinyASREngine.libraryVersion) · 端侧离线")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("引擎概览")
                }

                // Recommended language packs
                if !recommendedModels.isEmpty {
                    Section("常用语音模型（推荐）") {
                        ForEach(recommendedModels) { spec in
                            ModelRowView(spec: spec, modelManager: modelManager)
                        }
                    }
                }

                // Core optional / required assets
                if searchText.isEmpty {
                    Section("核心增强组件") {
                        ForEach(ModelCatalog.coreAssets) { asset in
                            CoreAssetRowView(asset: asset, modelManager: modelManager)
                        }
                    }
                }

                // All 75 languages
                if !otherModels.isEmpty {
                    Section("全部语言包（覆盖 75 种语言）") {
                        ForEach(otherModels) { spec in
                            ModelRowView(spec: spec, modelManager: modelManager)
                        }
                    }
                }

                // Inference settings
                if searchText.isEmpty {
                    Section {
                        Toggle("自动智能分段 (TinyPar)", isOn: $modelManager.autoParagraphEnabled)
                        Picker("解码精度 (Beam Width)", selection: $modelManager.beamWidth) {
                            Text("极速 (Beam 1)").tag(1)
                            Text("均衡 (Beam 4 · 推荐)").tag(4)
                        }
                        TextField("上下文关键词提示（如专有名词、人名）", text: $modelManager.contextBiasTitle)
                        TextField("补充背景说明（可选）", text: $modelManager.contextBiasNotes)
                    } header: {
                        Text("识别参数")
                    } footer: {
                        Text("所有模型来自 TelegramMessenger/TinyASR (Apache 2.0)，下载解压后完全在本地运行，不上传任何音频。")
                    }
                }
            }
            .navigationTitle("模型与设置")
            .searchable(text: $searchText, prompt: "搜索语言（如 中文、英语、ja、fr）")
        }
    }

    private func filterModels(_ models: [ASRModelSpec]) -> [ASRModelSpec] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return models }
        return models.filter {
            $0.displayNameZH.lowercased().contains(q) ||
            $0.displayNameEN.lowercased().contains(q) ||
            $0.languages.contains { $0.lowercased().contains(q) }
        }
    }
}

private struct ModelRowView: View {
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
                Text(spec.displayNameZH)
                    .font(.body.weight(.medium))
                Text("\(spec.displayNameEN) · ~\(String(format: "%.1f", spec.approxSizeMB)) MB")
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
                HStack(spacing: 8) {
                    ProgressView(value: pct)
                        .frame(width: 56)
                    Button {
                        modelManager.cancelDownload(id: spec.id)
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            case .decompressing:
                HStack(spacing: 6) {
                    ProgressView()
                    Text("解压中")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            case .idle, .failed:
                if isInstalled {
                    Menu {
                        ForEach(spec.languages, id: \.self) { lang in
                            Button("设为当前语言：\(ModelCatalog.languageLabel(for: lang))") {
                                modelManager.selectedLanguageCode = lang
                            }
                        }
                        Divider()
                        Button("删除模型", role: .destructive) {
                            modelManager.deleteModel(spec)
                        }
                    } label: {
                        Label("已安装", systemImage: "checkmark.circle.fill")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.green)
                    }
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
