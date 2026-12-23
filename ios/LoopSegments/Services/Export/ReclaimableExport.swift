import Foundation

/// An export kept on the phone that can be deleted to make room: a finished copy under `archive/`, or the
/// partial media of a paused export under `parked/`.
struct ReclaimableExport: Equatable {
    enum Kind: Equatable {
        case archived(stampSuffix: String)
        case partial(fileKey: String)
    }

    var kind: Kind
    var name: String
    /// When it was archived or paused.
    var date: Date
    /// Space it takes up. Partial files are sparse, so this can be far below their length.
    var bytes: Int64

    static func oldest(in exports: [ReclaimableExport], excludingFileKeys: Set<String>) -> ReclaimableExport? {
        exports
            .filter { export in
                guard export.bytes > 0 else { return false }
                if case .partial(let fileKey) = export.kind { return !excludingFileKeys.contains(fileKey) }
                return true
            }
            .min { $0.date < $1.date }
    }

    static func oldestOnDisk(excludingFileKeys: Set<String>) -> ReclaimableExport? {
        oldest(in: ExportMediaArchive.reclaimable() + ExportParkedMedia.reclaimable(), excludingFileKeys: excludingFileKeys)
    }

    /// Deletes exactly this export. A paused one also leaves the Paused list, as with Remove there.
    @MainActor
    func delete(activeFileKey: String?) {
        let log: (String) -> Void = { ExportRuntimeLog.mirror("Storage full: \($0)") }
        switch kind {
        case .archived(let stampSuffix):
            ExportMediaArchive.removeFiles(forStampSuffix: stampSuffix, log: log)
        case .partial(let fileKey):
            // Resumed while the pop-up was open: its media is in use again.
            guard fileKey != activeFileKey,
                  ExportParkedMedia.resolveParkDirectory(forFileKey: fileKey) != nil else { return }
            ExportParkedMedia.removePark(forFileKey: fileKey, log: log)
            if let entry = ResumeStore.shared.snapshotEntries().first(where: { $0.fileKey == fileKey }) {
                ResumeStore.shared.dismissPausedExport(entry)
            }
        }
    }

    static func allocatedBytes(of urls: [URL]) -> Int64 {
        urls.reduce(0) { sum, url in
            let values = try? url.resourceValues(forKeys: [.totalFileAllocatedSizeKey, .fileAllocatedSizeKey])
            return sum + Int64(values?.totalFileAllocatedSize ?? values?.fileAllocatedSize ?? 0)
        }
    }
}
