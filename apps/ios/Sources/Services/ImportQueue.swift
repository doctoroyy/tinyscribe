import Foundation
import Observation

struct ImportDestination: Sendable {
    var folderID: UUID? = nil
    var tags: [String] = []
    var diarize: Bool = false

    init(folderID: UUID? = nil, tags: [String] = [], diarize: Bool = false) {
        self.folderID = folderID
        self.tags = TranscriptOrganization.normalizeTags(tags)
        self.diarize = diarize
    }

    func apply(to record: inout TranscriptRecord, existingFolders: [Folder]) {
        if let folderID, existingFolders.contains(where: { $0.id == folderID }) {
            record.folderID = folderID
        }
        record.tags = TranscriptOrganization.normalizeTags(record.tags + tags)
    }
}

struct ImportQueueItem {
    let url: URL
    let needsSecurityScope: Bool
    var acquiredScope: Bool = false
    var destination = ImportDestination()
}

/// Serial FIFO for picked and externally shared media. Adding files never cancels active work.
@MainActor
@Observable
final class ImportQueue {
    typealias Processor = @MainActor (ImportQueueItem, Int) async -> Void

    private(set) var isRunning = false
    private(set) var total = 0
    private(set) var pendingCount = 0

    @ObservationIgnored private var pending: [ImportQueueItem] = []
    @ObservationIgnored private var task: Task<Void, Never>?

    func enqueue(
        _ urls: [URL],
        needsSecurityScope: Bool,
        destination: ImportDestination = ImportDestination(),
        onStart: @escaping @MainActor () -> Void,
        process: @escaping Processor,
        onFinish: @escaping @MainActor (Bool) -> Void
    ) {
        guard !urls.isEmpty else { return }
        let starting = !isRunning
        if starting {
            isRunning = true
            total = 0
            onStart()
        }
        for url in urls {
            let acquired = needsSecurityScope ? url.startAccessingSecurityScopedResource() : false
            pending.append(ImportQueueItem(url: url, needsSecurityScope: needsSecurityScope, acquiredScope: acquired, destination: destination))
        }
        total += urls.count
        pendingCount = pending.count

        if starting {
            launch(onStart: onStart, process: process, onFinish: onFinish)
        }
    }

    private func launch(
        onStart: @escaping @MainActor () -> Void,
        process: @escaping Processor,
        onFinish: @escaping @MainActor (Bool) -> Void
    ) {
        task = Task { @MainActor in
            var index = 0
            while !pending.isEmpty && !Task.isCancelled {
                let item = pending.removeFirst()
                pendingCount = pending.count
                await process(item, index)
                release(item)
                index += 1
            }

            let cancelled = Task.isCancelled
            task = nil
            onFinish(cancelled)
            // Files shared after the user cancelled are processed once the old task stops.
            if cancelled && !pending.isEmpty {
                total = pending.count
                onStart()
                launch(onStart: onStart, process: process, onFinish: onFinish)
                return
            }
            isRunning = false
        }
    }

    /// Cancels the active import and discards all files currently waiting.
    func cancel() {
        guard isRunning else { return }
        task?.cancel()
        for item in pending { release(item) }
        pending.removeAll()
        pendingCount = 0
    }

    func waitUntilIdle() async {
        while let current = task {
            await current.value
        }
    }

    private func release(_ item: ImportQueueItem) {
        if item.acquiredScope { item.url.stopAccessingSecurityScopedResource() }
    }
}
