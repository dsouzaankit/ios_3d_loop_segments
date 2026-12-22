import Foundation

/// Checks for the MP4 `moov` atom near the start: with it there, HTTP/WebDAV players (Skybox, DLNA) can open the
/// file without a full download.
enum MP4NetworkOptimize {
    static func moovPresentInFirstBytes(of fileURL: URL, scanBytes: Int) -> Bool {
        let fm = FileManager.default
        guard let handle = try? FileHandle(forReadingFrom: fileURL) else { return false }
        defer { try? handle.close() }
        let toRead = min(
            scanBytes,
            Int((try? fm.attributesOfItem(atPath: fileURL.path)[.size] as? NSNumber)?.intValue ?? scanBytes)
        )
        guard toRead > 8 else { return false }
        guard let data = try? handle.read(upToCount: toRead), data.count > 8 else { return false }
        return data.range(of: Data("moov".utf8)) != nil
    }
}
