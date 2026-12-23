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
    var files: [URL] = []

    static func allOnDisk() -> [ReclaimableExport] {
        ExportMediaArchive.reclaimable() + ExportParkedMedia.reclaimable()
    }

    /// Any thread. A paused export stays on the Paused list and downloads again from its checkpoint.
    /// False when nothing was deleted, e.g. partial media that was resumed meanwhile.
    func deleteMedia(log: @escaping (String) -> Void) -> Bool {
        switch kind {
        case .archived(let stampSuffix):
            return ExportMediaArchive.removeFiles(forStampSuffix: stampSuffix, log: log) > 0
        case .partial(let fileKey):
            return ExportParkedMedia.removePark(forFileKey: fileKey, log: log) > 0
        }
    }

    /// For the export log.
    var summary: String {
        let kindText: String
        switch kind {
        case .archived: kindText = "archived"
        case .partial: kindText = "partial, paused"
        }
        let when = date.formatted(date: .abbreviated, time: .shortened)
        return "“\(name)” (\(kindText) \(when), \(ExportDiskSpace.sizeText(bytes)))"
    }

    static func allocatedBytes(of urls: [URL]) -> Int64 {
        urls.reduce(0) { sum, url in
            let values = try? url.resourceValues(forKeys: [.totalFileAllocatedSizeKey, .fileAllocatedSizeKey])
            return sum + Int64(values?.totalFileAllocatedSize ?? values?.fileAllocatedSize ?? 0)
        }
    }
}
