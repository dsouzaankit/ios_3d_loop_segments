import Foundation

/// One companion request: a file in the pCloud inbox folder. Files are never changed after creation, only
/// deleted once received (by the phone or the companion), so neither side can overwrite the other's change.
struct PCloudInboxBatch: Decodable {
    struct Item: Decodable {
        var id: String
        var displayName: String
        var folderPath: String?
        var url: String?
        var urlExpiresAt: Double?
        var urlWanIP: String?
    }

    var id: String
    /// Unix seconds, PC clock.
    var createdAt: Double
    var items: [Item]
}

/// Reads export requests the PC companion left in pCloud, and tracks whether pCloud WebDAV answers.
/// Runs at each foreground, and on `POST /inbox_nudge.json` while the LAN server is up.
@MainActor
final class PCloudInbox: ObservableObject {
    static let shared = PCloudInbox()

    enum State: String {
        case idle, checking, ok
        /// pCloud WebDAV timed out, refused, or answered 5xx: the companion POSTs its items instead.
        case outage
        /// The phone itself has no internet.
        case offline
        /// Not signed in, or pCloud refused the login.
        case login
        /// A nudged file did not show up in time (pCloud Drive still uploading).
        case notUploaded = "not_uploaded"
        case failed
    }

    nonisolated static let defaultFolderPath = "/all_scripts/iOS apps/ios_3d_loop_segments/phone_inbox/"
    private static let folderKey = "pcloudInboxFolder"
    private static let ledgerKey = "pcloudInboxReceivedIds"
    private static let lastCreatedKey = "pcloudInboxLastCreatedAt"
    private static let ledgerMax = 500
    private static let retrySeconds: TimeInterval = 120
    private static let leftoverRetrySeconds: TimeInterval = 600
    private static let minScanGap: TimeInterval = 15
    private static let nudgeWaitSeconds: TimeInterval = 75

    weak var session: AppSession?

    @Published private(set) var state: State = .idle
    @Published private(set) var message = ""

    private var nudged: [String] = []
    private var nudgeDeadline = Date.distantPast
    private var scanRequested = false
    private var lastScanAt = Date.distantPast
    private var nextRetryAt: Date?
    private var worker: Task<Void, Never>?
    private var importedBatchIds: [String] = []

    private init() {}

    var folderPath: String {
        UserDefaults.standard.string(forKey: Self.folderKey) ?? Self.defaultFolderPath
    }

    // MARK: - Triggers

    /// Foreground: read the whole folder.
    func scan() {
        let gap = Date().timeIntervalSince(lastScanAt)
        guard gap >= Self.minScanGap else {
            nextRetryAt = Date().addingTimeInterval(Self.minScanGap - gap)
            return
        }
        scanRequested = true
        startWorker()
    }

    /// The companion just wrote these files: fetch them by name (much faster than a pCloud folder listing).
    func nudge(files: [String], folderPath: String?) {
        if let folderPath, Self.isSafeFolder(folderPath) {
            UserDefaults.standard.set(WebDAVURLBuilder.directoryListingPath(folderPath), forKey: Self.folderKey)
        }
        for name in files where Self.isSafeFileName(name) && !nudged.contains(name) {
            nudged.append(name)
        }
        guard !nudged.isEmpty else { return }
        nudgeDeadline = Date().addingTimeInterval(Self.nudgeWaitSeconds)
        setState(.checking, "Looking for \(nudged.count) new request(s)")
        startWorker()
    }

    /// Called by the LAN trigger poller (every 2 s while the app may work): retry after an outage or leftovers.
    func retryIfDue() {
        guard let due = nextRetryAt, Date() >= due, worker == nil else { return }
        nextRetryAt = nil
        scanRequested = true
        startWorker()
    }

    nonisolated static func isSafeFileName(_ name: String) -> Bool {
        name.range(of: #"^[A-Za-z0-9][A-Za-z0-9_-]*\.json$"#, options: .regularExpression) != nil
    }

    nonisolated static func isSafeFolder(_ path: String) -> Bool {
        path.hasPrefix("/") && path.count > 1 && !path.split(separator: "/").contains("..")
            && !path.contains("%") && !path.contains("?")
    }

    // MARK: - WebDAV health

    /// Network error or 5xx = outage; 401/403 = login; no internet on the phone is neither.
    nonisolated static func classify(_ error: Error) -> State {
        if case WebDAVError.httpStatus(let code, _) = error, code == 401 || code == 403 { return .login }
        let ns = error as NSError
        if ns.domain == NSURLErrorDomain,
           ns.code == NSURLErrorNotConnectedToInternet || ns.code == NSURLErrorDataNotAllowed {
            return .offline
        }
        return WebDAVMediaSession.isPCloudUnreachable(error) ? .outage : .failed
    }

    /// Also called when an export start or sign-in fails, so the flag does not depend on the inbox alone.
    func noteWebDAVFailure(_ error: Error) {
        let kind = Self.classify(error)
        guard kind != .failed else { return }
        let text: String
        switch kind {
        case .outage: text = "pCloud WebDAV is not responding (\(error.localizedDescription))"
        case .login: text = "pCloud refused the login — sign in again"
        default: text = "The phone has no internet connection"
        }
        setState(kind, text)
        if kind != .login { nextRetryAt = Date().addingTimeInterval(Self.retrySeconds) }
    }

    func noteWebDAVWorks() {
        if state == .outage || state == .offline || state == .login { setState(.ok, "pCloud WebDAV answers") }
    }

    // MARK: - Received ids

    private var received: [String] {
        UserDefaults.standard.stringArray(forKey: Self.ledgerKey) ?? []
    }

    /// Items not seen before (by inbox file or by POST); marks them as received.
    func takeNew(_ items: [PCloudInboxBatch.Item]) -> [PCloudInboxBatch.Item] {
        var ids = received
        var seen = Set(ids)
        let fresh = items.filter { !$0.id.isEmpty && !$0.displayName.isEmpty && seen.insert($0.id).inserted }
        guard !fresh.isEmpty else { return [] }
        ids.append(contentsOf: fresh.map(\.id))
        UserDefaults.standard.set(Array(ids.suffix(Self.ledgerMax)), forKey: Self.ledgerKey)
        return fresh
    }

    /// Stores the links and returns the queue rows.
    func queueItems(_ items: [PCloudInboxBatch.Item], batchId: String?) -> [PendingExportItem] {
        ExportLinkStore.add(items.compactMap { item in
            guard let url = item.url, url.lowercased().hasPrefix("https://") else { return nil }
            return ExportLink(
                id: item.id,
                url: url,
                expiresAt: item.urlExpiresAt,
                wanIP: item.urlWanIP,
                folderPath: item.folderPath,
                displayName: item.displayName
            )
        })
        return items.map {
            PendingExportItem(id: $0.id, folderPath: $0.folderPath, displayName: $0.displayName, batchId: batchId)
        }
    }

    // MARK: - Worker

    private func startWorker() {
        guard worker == nil else { return }
        worker = Task { @MainActor in
            await run()
            worker = nil
        }
    }

    private func run() async {
        while scanRequested || !nudged.isEmpty {
            guard let credentials = session?.credentials else {
                scanRequested = false
                nudged = []
                setState(.login, "Not signed in to pCloud")
                return
            }
            let reader = PCloudInboxReader(credentials: credentials, folderPath: folderPath)
            do {
                if scanRequested {
                    scanRequested = false
                    lastScanAt = Date()
                    if nudged.isEmpty { setState(.checking, "Reading the pCloud inbox") }
                    let names = try await reader.list().filter(Self.isSafeFileName)
                    try await importFiles(names, reader: reader)
                    nudged.removeAll { names.contains($0) }
                }
                if !nudged.isEmpty {
                    let found = try await importFiles(nudged, reader: reader)
                    nudged.removeAll { found.contains($0) }
                }
            } catch {
                scanRequested = false
                nudged = []
                SearchDebugLog.log("pCloud inbox: \(error.localizedDescription)")
                noteWebDAVFailure(error)
                if Self.classify(error) == .failed { setState(.failed, error.localizedDescription) }
                return
            }
            if nudged.isEmpty {
                if !scanRequested { setState(.ok, "pCloud inbox read") }
            } else if Date() > nudgeDeadline {
                nudged = []
                setState(.notUploaded, "The request is not in pCloud yet — checking again in 2 min")
                nextRetryAt = Date().addingTimeInterval(Self.retrySeconds)
            } else {
                try? await Task.sleep(nanoseconds: 3_000_000_000)
            }
        }
    }

    /// Which batches to take now: the newest always (a new request preempts, as a LAN POST does), older ones
    /// while they fit. The rest stay in pCloud.
    nonisolated static func accepted(createdAt: [Double], counts: [Int], queued: Int, maxItems: Int) -> Set<Int> {
        var free = maxItems - queued
        var taken = Set<Int>()
        for index in createdAt.indices.sorted(by: { createdAt[$0] > createdAt[$1] }) {
            guard taken.isEmpty || counts[index] <= free else { break }
            taken.insert(index)
            free -= counts[index]
        }
        return taken
    }

    /// Queue first, delete second: a crash in between leaves the file, and the received ids stop a second export.
    /// Returns the files that were there.
    @discardableResult
    private func importFiles(_ names: [String], reader: PCloudInboxReader) async throws -> Set<String> {
        var files: [(name: String, batch: PCloudInboxBatch)] = []
        var found = Set<String>()
        for name in names {
            guard let data = try await reader.read(name) else { continue }
            guard let batch = try? JSONDecoder().decode(PCloudInboxBatch.self, from: data) else {
                SearchDebugLog.log("pCloud inbox: \(name) is not readable JSON — left in place")
                continue
            }
            found.insert(name)
            files.append((name, batch))
        }
        guard !files.isEmpty else { return found }

        let queue = PendingExportQueue.shared
        let lastCreated = UserDefaults.standard.double(forKey: Self.lastCreatedKey)
        let accepted = Self.accepted(
            createdAt: files.map { $0.batch.createdAt },
            counts: files.map { $0.batch.items.count },
            queued: queue.count,
            maxItems: PendingExportQueue.maxItems
        )
        var preempts = false
        var done: [String] = []
        // Oldest first: each newer batch goes in front, so the newest ends up on top.
        for index in files.indices.sorted(by: { files[$0].batch.createdAt < files[$1].batch.createdAt })
            where accepted.contains(index) {
            let (name, batch) = files[index]
            let rows = queueItems(takeNew(batch.items), batchId: batch.id)
            if !rows.isEmpty {
                // A leftover older than what was already taken must not jump ahead of it.
                let isNew = batch.createdAt > lastCreated
                queue.enqueue(rows, mode: isNew ? .prepend : .append)
                preempts = preempts || isNew
                ExportRuntimeLog.mirror("pCloud inbox: \(rows.count) export(s) from \(name)")
            }
            importedBatchIds = Array((importedBatchIds + [batch.id]).suffix(20))
            done.append(name)
        }
        let newest = accepted.map { files[$0].batch.createdAt }.max() ?? 0
        UserDefaults.standard.set(max(lastCreated, newest), forKey: Self.lastCreatedKey)
        publishSnapshot()
        if preempts { queue.startFront() }
        if accepted.count < files.count {
            nextRetryAt = Date().addingTimeInterval(Self.leftoverRetrySeconds)
        }
        for name in done {
            do {
                try await reader.delete(name)
            } catch {
                SearchDebugLog.log("pCloud inbox: could not delete \(name): \(error.localizedDescription)")
                nextRetryAt = Date().addingTimeInterval(Self.retrySeconds)
            }
        }
        return found
    }

    // MARK: - LAN status

    private func setState(_ new: State, _ text: String) {
        if state != new {
            SearchDebugLog.log("pCloud inbox: \(new.rawValue) — \(text)")
        }
        state = new
        message = text
        publishSnapshot()
    }

    private nonisolated static let snapshotLock = NSLock()
    private nonisolated(unsafe) static var snapshot: [String: Any] = ["state": State.idle.rawValue]

    private func publishSnapshot() {
        let payload: [String: Any] = [
            "state": state.rawValue,
            "message": message,
            "webdavOutage": state == .outage,
            "importedBatchIds": importedBatchIds,
        ]
        Self.snapshotLock.lock()
        Self.snapshot = payload
        Self.snapshotLock.unlock()
    }

    /// `pcloudInbox` in `status.json` (LAN callbacks are not on the main actor).
    nonisolated static func statusPayload() -> [String: Any] {
        snapshotLock.lock()
        defer { snapshotLock.unlock() }
        // The companion POSTs direct links to a signed-out app only when it says it can export them (build 510+).
        return snapshot.merging(["linksWithoutLogin": true]) { _, new in new }
    }
}

/// The three WebDAV calls the inbox needs.
struct PCloudInboxReader {
    let credentials: WebDAVCredentials
    let folderPath: String

    /// A missing folder is an empty inbox.
    func list() async throws -> [String] {
        do {
            return try await WebDAVClient(credentials: credentials).list(path: folderPath)
                .filter { !$0.isDirectory }
                .map(\.name)
        } catch WebDAVError.httpStatus(404, _) {
            return []
        }
    }

    /// Nil when the file is not there (yet).
    func read(_ name: String) async throws -> Data? {
        let (data, status) = try await send("GET", name)
        if status == 404 { return nil }
        guard (200 ... 299).contains(status) else { throw WebDAVError.httpStatus(status) }
        return data
    }

    func delete(_ name: String) async throws {
        let (_, status) = try await send("DELETE", name)
        guard (200 ... 299).contains(status) || status == 404 else { throw WebDAVError.httpStatus(status) }
    }

    private func send(_ method: String, _ name: String) async throws -> (Data, Int) {
        guard let href = WebDAVURLBuilder.fileHref(name: name, inFolder: folderPath) else {
            throw WebDAVError.invalidResponse
        }
        var request = URLRequest(url: WebDAVURLBuilder.fileURL(href: href, baseURL: credentials.region.baseURL))
        request.httpMethod = method
        request.setValue(credentials.authorizationHeaderValue, forHTTPHeaderField: "Authorization")
        let (data, response) = try await WebDAVMediaSession.smallRequest(request)
        guard let http = response as? HTTPURLResponse else { throw WebDAVError.invalidResponse }
        return (data, http.statusCode)
    }
}
