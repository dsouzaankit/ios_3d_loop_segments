import Foundation

/// Finds unfinished exports by name for the Browse search, without the network. A folder walk can miss them:
/// exports start without listing their folder, so it need not be in the search cache, and the walk is short.
enum PausedExportSearch {
    struct Hit: Equatable {
        /// What Browse opens: the link for a direct-link export (it keeps the checkpoint), else the pCloud file.
        var item: WebDAVItem
        /// The same file as a folder listing gives it; nil when its pCloud folder is not known.
        var listedHref: String?
    }

    /// Newest first. Skips rows marked unavailable (the file has moved). `linkFolder` gives the pCloud folder of
    /// a direct link; without one ("Export from URL" on the LAN page) the row is matched by name only.
    static func hits(
        for query: String,
        in entries: [ResumeEntry],
        linkFolder: (_ href: String) -> String?
    ) -> [Hit] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty else { return [] }
        return entries
            .filter { $0.exportInProgress && !$0.isSourceUnavailable }
            .sorted { $0.updatedAt > $1.updatedAt }
            .compactMap { entry -> Hit? in
                let href = entry.href?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let name = entry.resolvedDisplayName
                guard !href.isEmpty, !name.isEmpty else { return nil }
                var listedHref: String? = href
                var searchedPath = href
                if href.lowercased().hasPrefix("http") {
                    let folder = linkFolder(href)
                    listedHref = folder.flatMap { WebDAVURLBuilder.fileHref(name: name, inFolder: $0) }
                    searchedPath = folder ?? ""
                }
                guard "\(searchedPath)/\(name)".lowercased().contains(needle) else { return nil }
                let item = WebDAVItem(href: href, name: name, isDirectory: false, contentLength: nil)
                return Hit(item: item, listedHref: listedHref)
            }
    }

    @MainActor
    static func hits(for query: String) -> [Hit] {
        hits(for: query, in: ResumeStore.shared.snapshotEntries()) { href in
            ExportLinkStore.link(forHref: href)?.folderPath
        }
    }

    /// Unfinished exports first, then what the search found, each file once.
    static func merge(_ hits: [Hit], with found: [WebDAVItem]) -> [WebDAVItem] {
        guard !hits.isEmpty else { return found }
        let byHref = Dictionary(found.map { ($0.href, $0) }, uniquingKeysWith: { first, _ in first })
        let shown = Set(hits.flatMap { [$0.item.href, $0.listedHref].compactMap { $0 } })
        // The listed item is preferred when it is the same one: it has the file size.
        return hits.map { byHref[$0.item.href] ?? $0.item } + found.filter { !shown.contains($0.href) }
    }
}
