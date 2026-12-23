import Foundation

/// Build HTTPS URLs for pCloud WebDAV file paths from PROPFIND `href` values.
enum WebDAVURLBuilder {
    private static let segmentAllowed: CharacterSet = {
        var set = CharacterSet.alphanumerics
        set.insert(charactersIn: "-._~!'()*")
        return set
    }()

    /// Path-only href for browsing (`/folder/`). Strips `https://webdav…` so region + auth stay consistent.
    static func normalizedHrefPath(_ href: String) -> String {
        let trimmed = href.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "/" }

        if let url = URL(string: trimmed),
           let scheme = url.scheme?.lowercased(),
           scheme == "https" || scheme == "http" {
            var path = url.path
            if path.isEmpty { path = "/" }
            if let query = url.query, !query.isEmpty {
                path += "?\(query)"
            }
            return path
        }

        // Do not prefix "/" here — relative PROPFIND hrefs must stay relative until resolveHref.
        return trimmed
    }

    /// Browse stack from the root down to a folder, so "Up" works wherever Browse was opened.
    static func folderStack(forListingPath listingPath: String) -> [String] {
        let dir = directoryListingPath(listingPath)
        guard dir != "/" else { return ["/"] }
        var stack = ["/"]
        let trimmed = dir.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        var accumulated = ""
        for part in trimmed.split(separator: "/") {
            accumulated += "/\(part)"
            stack.append(directoryListingPath(accumulated))
        }
        return stack
    }

    /// The folders directly inside `parent` that lie on the way to one of `paths`, sorted, without repeats.
    static func subfolders(of parent: String, onTheWayTo paths: [String]) -> [String] {
        let depth = folderStack(forListingPath: parent).count
        let children = paths.compactMap { path -> String? in
            let stack = folderStack(forListingPath: path)
            guard stack.count > depth, pathsEqual(stack[depth - 1], parent) else { return nil }
            return stack[depth]
        }
        return Set(children).sorted()
    }

    static func fileURL(href: String, baseURL: URL) -> URL {
        let path = normalizedHrefPath(href)
        return fileURLForPath(path, baseURL: baseURL)
    }

    static func displayName(fromHref href: String) -> String {
        let path = normalizedHrefPath(href).split(separator: "?", maxSplits: 1).first.map(String.init) ?? href
        let leaf = (path as NSString).lastPathComponent
        return leaf.removingPercentEncoding ?? leaf
    }

    /// Resolve PROPFIND `href` against the URL that was listed (RFC 3986 — handles `remote.php/dav/...` paths).
    static func resolveHref(_ href: String, relativeTo listingURL: URL) -> String {
        let trimmed = href.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "/" }

        let resolved: URL
        if let absolute = URL(string: trimmed), absolute.scheme != nil {
            resolved = absolute
        } else if let relative = URL(string: trimmed, relativeTo: listingURL) {
            resolved = relative
        } else if trimmed.hasPrefix("/") {
            return canonicalBrowsePath(trimmed)
        } else {
            return canonicalBrowsePath("/\(trimmed)")
        }

        var path = resolved.path
        if path.isEmpty { path = "/" }
        if let query = resolved.query, !query.isEmpty {
            path += "?\(query)"
        }
        return path
    }

    /// Path used in `pathStack` / PROPFIND (`/remote.php/dav/files/.../folder/`).
    static func canonicalBrowsePath(_ path: String) -> String {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != "/" else { return "/" }
        if trimmed.hasPrefix("/") { return trimmed }
        return "/\(trimmed)"
    }

    static func directoryListingPath(_ path: String) -> String {
        let normalized = canonicalBrowsePath(normalizedHrefPath(path))
        if normalized == "/" { return "/" }
        return normalized.hasSuffix("/") ? normalized : normalized + "/"
    }

    /// Same `href` (so the same `fileKey`) a listing of `folderPath` gives for `name`, without listing it.
    /// Nil when it can't be built safely: `fileURL` would decode `%` and cut at `?`.
    static func fileHref(name: String, inFolder folderPath: String) -> String? {
        let folder = directoryListingPath(folderPath)
        let unsafe = CharacterSet(charactersIn: "%?")
        guard !name.isEmpty, name != ".", name != "..", !name.contains("/"),
              name.rangeOfCharacter(from: unsafe) == nil,
              folder.rangeOfCharacter(from: unsafe) == nil else { return nil }
        return folder + name
    }

    static func pathsEqual(_ a: String, _ b: String) -> Bool {
        let lhs = directoryListingPath(a).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let rhs = directoryListingPath(b).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return lhs == rhs
    }

    private static func fileURLForPath(_ path: String, baseURL: URL) -> URL {
        let pathOnly = path.split(separator: "?", maxSplits: 1).first.map(String.init) ?? path
        let decoded = pathOnly.removingPercentEncoding ?? pathOnly
        let segments = decoded.split(separator: "/", omittingEmptySubsequences: true).map(String.init)

        guard var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: true) else {
            let base = baseURL.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            let encodedPath = segments.map { encodeSegment($0) }.joined(separator: "/")
            if segments.isEmpty { return baseURL }
            return URL(string: "\(base)/\(encodedPath)")!
        }

        if segments.isEmpty {
            return baseURL
        }
        components.percentEncodedPath = "/" + segments.map { encodeSegment($0) }.joined(separator: "/")
        guard let url = components.url else {
            let base = baseURL.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            let encodedPath = segments.map { encodeSegment($0) }.joined(separator: "/")
            return URL(string: "\(base)/\(encodedPath)")!
        }
        return url
    }

    private static func encodeSegment(_ segment: String) -> String {
        segment.addingPercentEncoding(withAllowedCharacters: segmentAllowed) ?? segment
    }
}
