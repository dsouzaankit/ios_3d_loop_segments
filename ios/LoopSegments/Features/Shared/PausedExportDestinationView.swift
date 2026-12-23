import SwiftUI

/// Resolves a paused or pinned resume row to `ExportView` (listing match, or unavailable if the saved folder moved).
struct PausedExportDestinationView: View {
    @EnvironmentObject private var session: AppSession
    @ObservedObject private var resumeStore = ResumeStore.shared
    let entry: ResumeEntry
    let browsing: [WebDAVItem]

    @State private var searchItem: WebDAVItem?
    @State private var isSearching = false
    @State private var searchStatusLine = ""
    @State private var resolveError: String?

    /// A direct-link export resumes from its link: no folder listing, so it works while pCloud WebDAV is down
    /// and keeps its checkpoint (the listed file is another `fileKey`). If the link no longer works,
    /// `startExport` falls back to the pCloud path. Set once: the link is dropped when the export ends.
    @MainActor
    init(entry: ResumeEntry, browsing: [WebDAVItem]) {
        self.entry = entry
        self.browsing = browsing
        let hasLink = ExportLinkStore.link(forHref: entry.href) != nil
        _searchItem = State(initialValue: hasLink ? ResumeStore.shared.webDAVItem(for: entry) : nil)
    }

    private var liveEntry: ResumeEntry {
        resumeStore.snapshotEntries().first { $0.fileKey == entry.fileKey } ?? entry
    }

    var body: some View {
        Group {
            if liveEntry.isSourceUnavailable {
                unavailableView
            } else if let item = searchItem {
                ExportView(item: item)
            } else if let item = resumeStore.resolveItem(for: liveEntry, browsing: browsing), !browsing.isEmpty {
                ExportView(item: item)
            } else if isSearching {
                VStack(spacing: 12) {
                    ProgressView()
                    Text("Finding \(liveEntry.resolvedDisplayName.isEmpty ? "paused export" : liveEntry.resolvedDisplayName)…")
                        .font(.subheadline)
                    if !searchStatusLine.isEmpty {
                        Text(searchStatusLine)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .lineLimit(4)
                            .padding(.horizontal)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ContentUnavailableView {
                    Label(notFoundTitle, systemImage: "film")
                } description: {
                    Text(notFoundDescription)
                } actions: {
                    if !liveEntry.isSourceUnavailable {
                        Button("Try again") {
                            Task { await resolveViaFolderList() }
                        }
                    }
                }
            }
        }
        .navigationTitle(liveEntry.resolvedDisplayName.isEmpty ? "Paused export" : liveEntry.resolvedDisplayName)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            if searchItem != nil { return }
            resumeStore.reconcilePausedWithWorkingSource()
            if liveEntry.isSourceUnavailable { return }
            if !browsing.isEmpty, resumeStore.resolveItem(for: liveEntry, browsing: browsing) != nil {
                return
            }
            await resolveViaFolderList()
        }
    }

    private var unavailableView: some View {
        List {
            Section {
                Label("Unavailable", systemImage: "icloud.slash")
                    .font(.body.weight(.semibold))
                Text(ResumeStore.pCloudSourceUnavailableMessage)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Section {
                Button("Copy name") {
                    UIPasteboard.general.string = liveEntry.resolvedDisplayName
                }
                Button("Search in Browse") {
                    session.pendingBrowseSearch = liveEntry.resolvedDisplayName
                    session.selectedMainTab = .browse
                }
                Button("Remove from Paused", role: .destructive) {
                    resumeStore.dismissPausedExport(liveEntry)
                }
            }
        }
        .listStyle(.insetGrouped)
    }

    private var notFoundTitle: String {
        liveEntry.pinnedCompleted ? "Source not found yet" : "File not in this folder"
    }

    private var notFoundDescription: String {
        if let resolveError, !resolveError.isEmpty {
            return resolveError
        }
        if liveEntry.pinnedCompleted {
            return ResumeStore.pCloudSourceUnavailableMessage
        }
        return ResumeStore.pCloudSourceUnavailableMessage
    }

    /// The link itself if pCloud still serves it, else the same file name in a folder this phone knows.
    private func resolveUnstoredLink() async {
        let entry = liveEntry
        let name = entry.resolvedDisplayName
        searchStatusLine = "Checking the direct link…"
        let refusal = await ExportLinkStore.refusal(of: entry.href ?? "")
        guard !Task.isCancelled else { return }
        if refusal == nil {
            searchItem = resumeStore.webDAVItem(for: entry)
            return
        }
        SearchDebugLog.log("resume resolve UI: link not usable (\(refusal ?? "")) — looking for \(name) in known folders")
        searchStatusLine = "The link no longer works. Looking for the file in known pCloud folders…"
        do {
            if let credentials = try await session.prepareCredentialsForSearch(),
               let match = try await PausedExportSearch.findFile(
                   named: name,
                   in: PausedExportSearch.knownFolders(
                       entries: resumeStore.snapshotEntries(),
                       bookmarks: FolderBookmarkStore.shared.bookmarks().map(\.listingPath),
                       recent: SearchLocationCache.listingPaths()
                   ),
                   credentials: credentials,
                   progress: { checking, done, total in
                       let names = checking.map { ($0 as NSString).lastPathComponent }.joined(separator: ", ")
                       searchStatusLine = "The link no longer works. Looking in known pCloud folders "
                           + "(\(done) of \(total) checked): \(names)"
                   }
               ) {
                searchItem = match
                return
            }
        } catch is CancellationError {
            return
        } catch {
            SearchDebugLog.log("resume resolve UI: known folders — \(error.localizedDescription)")
        }
        resolveError = "This export was started from a direct link that no longer works, and the file was not found "
            + "in the pCloud folders this phone knows. Send it again from the web companion, then remove this row."
    }

    private func resolveViaFolderList() async {
        guard searchItem == nil, !liveEntry.isSourceUnavailable else { return }
        SearchDebugLog.ensureReady()
        isSearching = true
        searchStatusLine = "Checking saved pCloud folder…"
        resolveError = nil
        defer { isSearching = false }

        if ExportLinkStore.isUnstoredLink(href: liveEntry.href) {
            await resolveUnstoredLink()
            return
        }

        let folder = liveEntry.folderPath?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !folder.isEmpty else {
            resumeStore.markPCloudSourceUnavailable(
                displayName: liveEntry.resolvedDisplayName,
                href: liveEntry.href,
                folderPath: nil
            )
            resolveError = ResumeStore.pCloudSourceUnavailableMessage
            return
        }

        searchStatusLine = "Checking \(folder)"
        let credentials: WebDAVCredentials
        do {
            guard let prepared = try await session.prepareCredentialsForSearch() else {
                SearchDebugLog.log("resume resolve UI: not signed in")
                resolveError = "Sign in to check the saved pCloud folder."
                return
            }
            credentials = prepared
        } catch is CancellationError {
            return
        } catch {
            SearchDebugLog.log("resume resolve UI: prepare failed — \(error.localizedDescription)")
            resolveError = error.localizedDescription
            return
        }

        do {
            let match = try await AlternateExportFilePicker.findVideo(
                named: liveEntry.resolvedDisplayName,
                in: folder,
                credentials: credentials
            )
            searchItem = match
            resumeStore.backfillHrefs(from: [match])
            searchStatusLine = ""
        } catch is CancellationError {
            SearchDebugLog.log("resume resolve UI: cancelled")
        } catch {
            SearchDebugLog.log("resume resolve UI: folder miss — \(error.localizedDescription)")
            if WebDAVMediaSession.isPCloudUnreachable(error) {
                resolveError = "pCloud WebDAV is not responding — try again later."
                return
            }
            resumeStore.markPCloudSourceUnavailable(
                displayName: liveEntry.resolvedDisplayName,
                href: liveEntry.href,
                folderPath: folder
            )
            resolveError = ResumeStore.pCloudSourceUnavailableMessage
        }
    }
}
