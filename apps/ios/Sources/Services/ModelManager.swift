import Foundation
import Observation

public enum ModelDownloadState: Equatable {
    case idle
    case downloading(Double)
    case decompressing
    case failed(String)
}

@MainActor
@Observable
public final class ModelManager {
    public let modelsDirectory: URL
    public let llmModelsDirectory: URL
    public private(set) var installedModelIDs: Set<String> = []
    public private(set) var installedCoreIDs: Set<String> = []
    public private(set) var installedLLMModelIDs: Set<String> = []
    public private(set) var downloadStates: [String: ModelDownloadState] = [:]
    public private(set) var totalStorageBytes: Int64 = 0

    public var selectedLanguageCode: String {
        didSet { UserDefaults.standard.set(selectedLanguageCode, forKey: "tinyscribe.selectedLanguage") }
    }
    public var autoParagraphEnabled: Bool {
        didSet { UserDefaults.standard.set(autoParagraphEnabled, forKey: "tinyscribe.autoParagraph") }
    }
    public var beamWidth: Int {
        didSet { UserDefaults.standard.set(beamWidth, forKey: "tinyscribe.beamWidth") }
    }
    public var contextBiasTitle: String {
        didSet { UserDefaults.standard.set(contextBiasTitle, forKey: "tinyscribe.contextTitle") }
    }
    public var contextBiasNotes: String {
        didSet { UserDefaults.standard.set(contextBiasNotes, forKey: "tinyscribe.contextNotes") }
    }

    // Local LLM correction preferences
    public var selectedLLMModelID: String {
        didSet { UserDefaults.standard.set(selectedLLMModelID, forKey: "tinyscribe.selectedLLMModelID") }
    }
    public var autoCorrectionEnabled: Bool {
        didSet { UserDefaults.standard.set(autoCorrectionEnabled, forKey: "tinyscribe.autoCorrectionEnabled") }
    }
    public var defaultCorrectionMode: CorrectionMode {
        didSet { UserDefaults.standard.set(defaultCorrectionMode.rawValue, forKey: "tinyscribe.defaultCorrectionMode") }
    }
    public var selectedCustomPromptID: UUID? {
        didSet {
            if let id = selectedCustomPromptID {
                UserDefaults.standard.set(id.uuidString, forKey: "tinyscribe.selectedCustomPromptID")
            } else {
                UserDefaults.standard.removeObject(forKey: "tinyscribe.selectedCustomPromptID")
            }
        }
    }

    private var activeTasks: [String: Task<Void, Never>] = [:]

    public init(modelsDirectory: URL? = nil) {
        if let custom = modelsDirectory {
            self.modelsDirectory = custom
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            self.modelsDirectory = appSupport.appendingPathComponent("TinyScribe/Models", isDirectory: true)
        }
        self.llmModelsDirectory = self.modelsDirectory.appendingPathComponent("LLM", isDirectory: true)
        try? FileManager.default.createDirectory(at: self.modelsDirectory, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: self.llmModelsDirectory, withIntermediateDirectories: true)

        self.selectedLanguageCode = UserDefaults.standard.string(forKey: "tinyscribe.selectedLanguage") ?? "zh"
        if UserDefaults.standard.object(forKey: "tinyscribe.autoParagraph") == nil {
            self.autoParagraphEnabled = true
        } else {
            self.autoParagraphEnabled = UserDefaults.standard.bool(forKey: "tinyscribe.autoParagraph")
        }
        let savedBeam = UserDefaults.standard.integer(forKey: "tinyscribe.beamWidth")
        self.beamWidth = savedBeam > 0 ? savedBeam : 4
        self.contextBiasTitle = UserDefaults.standard.string(forKey: "tinyscribe.contextTitle") ?? ""
        self.contextBiasNotes = UserDefaults.standard.string(forKey: "tinyscribe.contextNotes") ?? ""

        self.selectedLLMModelID = UserDefaults.standard.string(forKey: "tinyscribe.selectedLLMModelID")
            ?? LLMModelCatalog.defaultRecommended.id
        if UserDefaults.standard.object(forKey: "tinyscribe.autoCorrectionEnabled") == nil {
            self.autoCorrectionEnabled = true
        } else {
            self.autoCorrectionEnabled = UserDefaults.standard.bool(forKey: "tinyscribe.autoCorrectionEnabled")
        }
        if let rawMode = UserDefaults.standard.string(forKey: "tinyscribe.defaultCorrectionMode"),
           let parsedMode = CorrectionMode(rawValue: rawMode) {
            self.defaultCorrectionMode = parsedMode
        } else {
            self.defaultCorrectionMode = .lightFix
        }

        if let rawPromptID = UserDefaults.standard.string(forKey: "tinyscribe.selectedCustomPromptID"),
           let parsedPromptID = UUID(uuidString: rawPromptID) {
            self.selectedCustomPromptID = parsedPromptID
        } else {
            self.selectedCustomPromptID = nil
        }

        refreshInstalledState()
    }

    public var currentContextBias: ContextBiasing {
        let cleanTitle = CustomVocabularyStore.sanitizeBiasNotesForTinyASR(contextBiasTitle)
        let cleanNotes = CustomVocabularyStore.sanitizeBiasNotesForTinyASR(contextBiasNotes)
        return ContextBiasing(title: cleanTitle, description: cleanNotes, caption: "", score: 1.5)
    }

    public func contextBias(incorporating vocabulary: CustomVocabularyStore?, isPro: Bool) -> ContextBiasing {
        let cleanTitle = CustomVocabularyStore.sanitizeBiasNotesForTinyASR(contextBiasTitle)
        let cleanNotes = CustomVocabularyStore.sanitizeBiasNotesForTinyASR(contextBiasNotes)
        guard isPro, let vocab = vocabulary else {
            return ContextBiasing(title: cleanTitle, description: cleanNotes, caption: "", score: 1.5)
        }
        let biasTerms = vocab.asrBiasString
        guard !biasTerms.isEmpty else {
            return ContextBiasing(title: cleanTitle, description: cleanNotes, caption: "", score: 1.5)
        }
        let mergedNotes = cleanNotes.isEmpty ? biasTerms : "\(cleanNotes) \(biasTerms)"
        return ContextBiasing(title: cleanTitle, description: mergedNotes, caption: "", score: 1.8)
    }

    /// Returns a clean deduplicated hotwords array suitable for Apple SpeechAnalyzer `contextualStrings`.
    public func hotwordsList(incorporating vocabulary: CustomVocabularyStore?, isPro: Bool) -> [String] {
        var combined: [String] = []
        if isPro, let vocab = vocabulary {
            combined.append(contentsOf: vocab.termsList)
        }
        let separators = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "、,，;；|/"))
        let titleTerms = contextBiasTitle.components(separatedBy: separators).filter { !$0.isEmpty }
        let noteTerms = contextBiasNotes.components(separatedBy: separators).filter { !$0.isEmpty }
        combined.append(contentsOf: titleTerms)
        combined.append(contentsOf: noteTerms)
        return AppleSpeechTranscriberService.cleanHotwords(combined)
    }

    public func localURL(for fileName: String) -> URL {
        modelsDirectory.appendingPathComponent(fileName)
    }

    public func llmModelURL(for spec: LLMModelSpec) -> URL {
        llmModelsDirectory.appendingPathComponent(spec.fileName)
    }

    public var vadURL: URL { localURL(for: ModelCatalog.sileroVAD.localFileName) }
    public var paraURL: URL { localURL(for: ModelCatalog.tinyPar.localFileName) }
    public var lidURL: URL { localURL(for: ModelCatalog.tinyLID.localFileName) }

    public var hasVAD: Bool { installedCoreIDs.contains(ModelCatalog.sileroVAD.id) }
    public var hasPara: Bool { installedCoreIDs.contains(ModelCatalog.tinyPar.id) }
    public var hasLID: Bool { installedCoreIDs.contains(ModelCatalog.tinyLID.id) }

    public var hasAnyLLMInstalled: Bool { !installedLLMModelIDs.isEmpty }

    public var activeLLMModel: LLMModelSpec? {
        if let selected = LLMModelCatalog.model(id: selectedLLMModelID),
           installedLLMModelIDs.contains(selected.id) {
            return selected
        }
        return LLMModelCatalog.allModels.first { installedLLMModelIDs.contains($0.id) }
    }

    public var activeLLMModelURL: URL? {
        guard let active = activeLLMModel else { return nil }
        return llmModelURL(for: active)
    }

    public var installedLanguages: [String] {
        var langs: [String] = []
        for spec in ModelCatalog.allModels where installedModelIDs.contains(spec.id) {
            for lang in spec.languages where !langs.contains(lang) {
                langs.append(lang)
            }
        }
        return langs
    }

    public func modelSpec(supporting languageCode: String) -> ASRModelSpec? {
        let lower = languageCode.lowercased()
        return ModelCatalog.allModels.first { spec in
            installedModelIDs.contains(spec.id) && spec.languages.contains { $0.lowercased() == lower }
        }
    }

    public func modelURL(for spec: ASRModelSpec) -> URL {
        localURL(for: spec.localFileName)
    }

    public func isReady(for languageCode: String) -> Bool {
        hasVAD && modelSpec(supporting: languageCode) != nil
    }

    public func refreshInstalledState() {
        var modelSet: Set<String> = []
        for spec in ModelCatalog.allModels {
            if FileManager.default.fileExists(atPath: modelURL(for: spec).path) {
                modelSet.insert(spec.id)
            }
        }
        var coreSet: Set<String> = []
        for asset in ModelCatalog.coreAssets {
            if FileManager.default.fileExists(atPath: localURL(for: asset.localFileName).path) {
                coreSet.insert(asset.id)
            }
        }
        var llmSet: Set<String> = []
        for spec in LLMModelCatalog.allModels {
            let path = llmModelURL(for: spec).path
            if FileManager.default.fileExists(atPath: path) {
                llmSet.insert(spec.id)
            }
        }
        installedModelIDs = modelSet
        installedCoreIDs = coreSet
        installedLLMModelIDs = llmSet

        if !installedLanguages.isEmpty && !installedLanguages.contains(selectedLanguageCode) {
            selectedLanguageCode = installedLanguages.first!
        }
        if !installedLLMModelIDs.contains(selectedLLMModelID),
           let firstInstalled = LLMModelCatalog.allModels.first(where: { installedLLMModelIDs.contains($0.id) }) {
            selectedLLMModelID = firstInstalled.id
        }

        var total: Int64 = 0
        for dir in [modelsDirectory, llmModelsDirectory] {
            if let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey]) {
                for file in files {
                    if let vals = try? file.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
                       vals.isRegularFile == true,
                       let size = vals.fileSize {
                        total += Int64(size)
                    }
                }
            }
        }
        totalStorageBytes = total
    }

    public func downloadModel(_ spec: ASRModelSpec) {
        guard activeTasks[spec.id] == nil else { return }
        let task = Task {
            defer { activeTasks[spec.id] = nil }
            do {
                if !hasVAD {
                    try await fetchAndInstall(
                        id: ModelCatalog.sileroVAD.id,
                        remoteURL: ModelCatalog.sileroVAD.downloadURL,
                        destinationURL: vadURL,
                        reportProgressKey: spec.id,
                        progressScale: (0.0, 0.08)
                    )
                }
                if !hasPara {
                    try? await fetchAndInstall(
                        id: ModelCatalog.tinyPar.id,
                        remoteURL: ModelCatalog.tinyPar.downloadURL,
                        destinationURL: paraURL,
                        reportProgressKey: spec.id,
                        progressScale: (0.08, 0.12)
                    )
                }
                try await fetchAndInstall(
                    id: spec.id,
                    remoteURL: spec.downloadURL,
                    destinationURL: modelURL(for: spec),
                    reportProgressKey: spec.id,
                    progressScale: (0.12, 1.0)
                )
                downloadStates[spec.id] = .idle
                refreshInstalledState()
                if let firstLang = spec.languages.first, !installedLanguages.contains(selectedLanguageCode) {
                    selectedLanguageCode = firstLang
                }
            } catch is CancellationError {
                downloadStates[spec.id] = .idle
            } catch {
                downloadStates[spec.id] = .failed(error.localizedDescription)
            }
        }
        activeTasks[spec.id] = task
    }

    public func downloadCoreAsset(_ asset: CoreAssetSpec) {
        guard activeTasks[asset.id] == nil else { return }
        let task = Task {
            defer { activeTasks[asset.id] = nil }
            do {
                try await fetchAndInstall(
                    id: asset.id,
                    remoteURL: asset.downloadURL,
                    destinationURL: localURL(for: asset.localFileName),
                    reportProgressKey: asset.id,
                    progressScale: (0.0, 1.0)
                )
                downloadStates[asset.id] = .idle
                refreshInstalledState()
            } catch is CancellationError {
                downloadStates[asset.id] = .idle
            } catch {
                downloadStates[asset.id] = .failed(error.localizedDescription)
            }
        }
        activeTasks[asset.id] = task
    }

    public func downloadLLMModel(_ spec: LLMModelSpec) {
        guard activeTasks[spec.id] == nil else { return }
        let task = Task {
            defer { activeTasks[spec.id] = nil }
            let destinationURL = llmModelURL(for: spec)
            let stagingURL = llmModelsDirectory.appendingPathComponent(".dl-\(UUID().uuidString).gguf")
            defer { try? FileManager.default.removeItem(at: stagingURL) }

            do {
                downloadStates[spec.id] = .downloading(0.0)
                let downloader = ProgressDownloader(
                    destinationStagingURL: stagingURL,
                    timeoutSeconds: 3600
                ) { fraction in
                    Task { @MainActor [weak self] in
                        self?.downloadStates[spec.id] = .downloading(min(0.99, fraction))
                    }
                }
                let stagedFile = try await downloader.download(from: spec.downloadURL)
                try Task.checkCancellation()

                if FileManager.default.fileExists(atPath: destinationURL.path) {
                    try FileManager.default.removeItem(at: destinationURL)
                }
                try FileManager.default.moveItem(at: stagedFile, to: destinationURL)

                downloadStates[spec.id] = .idle
                selectedLLMModelID = spec.id
                refreshInstalledState()
            } catch is CancellationError {
                downloadStates[spec.id] = .idle
            } catch {
                downloadStates[spec.id] = .failed(error.localizedDescription)
            }
        }
        activeTasks[spec.id] = task
    }

    public func cancelDownload(id: String) {
        activeTasks[id]?.cancel()
        activeTasks[id] = nil
        downloadStates[id] = .idle
    }

    public func deleteModel(_ spec: ASRModelSpec) {
        cancelDownload(id: spec.id)
        try? FileManager.default.removeItem(at: modelURL(for: spec))
        refreshInstalledState()
    }

    public func deleteCoreAsset(_ asset: CoreAssetSpec) {
        cancelDownload(id: asset.id)
        try? FileManager.default.removeItem(at: localURL(for: asset.localFileName))
        refreshInstalledState()
    }

    public func deleteLLMModel(_ spec: LLMModelSpec) {
        cancelDownload(id: spec.id)
        try? FileManager.default.removeItem(at: llmModelURL(for: spec))
        refreshInstalledState()
    }

    private func fetchAndInstall(
        id: String,
        remoteURL: URL,
        destinationURL: URL,
        reportProgressKey: String,
        progressScale: (Double, Double)
    ) async throws {
        downloadStates[reportProgressKey] = .downloading(progressScale.0)
        let tempGzURL = modelsDirectory.appendingPathComponent(".dl-\(UUID().uuidString).gz")
        defer { try? FileManager.default.removeItem(at: tempGzURL) }

        let downloader = ProgressDownloader(
            destinationStagingURL: tempGzURL,
            timeoutSeconds: 600
        ) { fraction in
            Task { @MainActor [weak self] in
                let scaled = progressScale.0 + (progressScale.1 - progressScale.0) * fraction
                self?.downloadStates[reportProgressKey] = .downloading(min(0.99, scaled))
            }
        }

        let downloadedURL = try await downloader.download(from: remoteURL)
        try Task.checkCancellation()

        downloadStates[reportProgressKey] = .decompressing
        try await Task.detached(priority: .userInitiated) {
            try GzipDecompressor.decompressFile(at: downloadedURL, to: destinationURL)
        }.value
    }
}

private final class ProgressDownloader: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let destinationStagingURL: URL
    private let timeoutSeconds: TimeInterval
    private let onProgress: @Sendable (Double) -> Void
    private var continuation: CheckedContinuation<URL, Error>?
    private var session: URLSession?

    init(
        destinationStagingURL: URL,
        timeoutSeconds: TimeInterval = 600,
        onProgress: @escaping @Sendable (Double) -> Void
    ) {
        self.destinationStagingURL = destinationStagingURL
        self.timeoutSeconds = timeoutSeconds
        self.onProgress = onProgress
        super.init()
    }

    func download(from url: URL) async throws -> URL {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { cont in
                self.continuation = cont
                let config = URLSessionConfiguration.default
                config.waitsForConnectivity = true
                config.timeoutIntervalForRequest = 60
                config.timeoutIntervalForResource = timeoutSeconds
                let s = URLSession(configuration: config, delegate: self, delegateQueue: nil)
                self.session = s
                s.downloadTask(with: url).resume()
            }
        } onCancel: {
            self.session?.invalidateAndCancel()
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        if totalBytesExpectedToWrite > 0 {
            let fraction = Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)
            onProgress(min(1.0, max(0.0, fraction)))
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        if let http = downloadTask.response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            let err = NSError(domain: "ModelDownload", code: http.statusCode, userInfo: [
                NSLocalizedDescriptionKey: "下载失败 (HTTP \(http.statusCode))"
            ])
            continuation?.resume(throwing: err)
            continuation = nil
            session.finishTasksAndInvalidate()
            return
        }
        do {
            if FileManager.default.fileExists(atPath: destinationStagingURL.path) {
                try FileManager.default.removeItem(at: destinationStagingURL)
            }
            try FileManager.default.moveItem(at: location, to: destinationStagingURL)
            continuation?.resume(returning: destinationStagingURL)
        } catch {
            continuation?.resume(throwing: error)
        }
        continuation = nil
        session.finishTasksAndInvalidate()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error {
            continuation?.resume(throwing: error)
            continuation = nil
            session.finishTasksAndInvalidate()
        }
    }
}
