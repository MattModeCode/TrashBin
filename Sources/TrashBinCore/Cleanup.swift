import Foundation

/// Everything TrashBin may offer to clear. This list is the safety boundary:
/// nothing outside these patterns can be cleaned from the Clean up screen.
public enum CleanupKind: String, CaseIterable, Identifiable, Sendable {
    case appCaches, browserCaches, packageCaches, xcodeBuilds, logs
    case toolDownloads, xcodeArchives, installers

    public var id: String { rawValue }

    /// Safe kinds are rebuilt automatically. The others need a look first and are never preselected.
    public var isSafe: Bool {
        switch self {
        case .appCaches, .browserCaches, .packageCaches, .xcodeBuilds, .logs: true
        case .toolDownloads, .xcodeArchives, .installers: false
        }
    }

    /// Paths relative to the home folder. `*` matches one name and never a hidden one.
    var patterns: [String] {
        switch self {
        case .appCaches: [
            "Library/Caches/*",
            "Library/Containers/*/Data/Library/Caches/*",
            "Library/Application Support/*/Cache",
            "Library/Application Support/*/Code Cache",
            "Library/Application Support/*/GPUCache",
        ]
        case .browserCaches: [
            "Library/Caches/Google/Chrome*", "Library/Caches/Chromium", "Library/Caches/Firefox", "Library/Caches/Mozilla", "Library/Caches/zen",
            "Library/Caches/BraveSoftware/*", "Library/Caches/Microsoft Edge", "Library/Caches/Vivaldi",
            "Library/Caches/company.thebrowser.*", "Library/Caches/com.operasoftware.*",
        ]
        case .packageCaches: [
            "Library/Caches/Homebrew", "Library/Caches/pip", "Library/Caches/Yarn", "Library/Caches/pnpm",
            "Library/Caches/go-build", "Library/Caches/CocoaPods", "Library/Caches/node-gyp", "Library/Caches/org.swift.swiftpm",
            ".npm/_cacache", ".npm/_npx", ".cache/uv", ".cache/pip", ".gradle/caches", ".cargo/registry/cache", ".bun/install/cache",
        ]
        case .xcodeBuilds: [
            "Library/Developer/Xcode/DerivedData/*", "Library/Developer/Xcode/DocumentationCache/*", "Library/Developer/CoreSimulator/Caches/*",
        ]
        case .logs: ["Library/Logs/*"]
        case .toolDownloads: [".cache/*", "Library/Caches/ms-playwright*"]
        case .xcodeArchives: ["Library/Developer/Xcode/Archives/*/*", "Library/Developer/Xcode/* DeviceSupport/*"]
        case .installers: ["Downloads/*.dmg", "Downloads/*.pkg", "Downloads/*.xip"]
        }
    }

    /// Names the patterns above would catch but that belong to macOS or to another kind.
    var exclusions: [String] {
        switch self {
        case .appCaches: [
            "Library/Caches/com.apple.*", "Library/Caches/CloudKit", "Library/Containers/com.apple.*/Data/Library/Caches/*",
            "Library/Containers/*/Data/Library/Caches/com.apple.*",
            "Library/Caches/Google", "Library/Caches/BraveSoftware", "Library/Caches/ms-playwright*",
        ] + (CleanupKind.browserCaches.patterns + CleanupKind.packageCaches.patterns)
        case .toolDownloads: CleanupKind.packageCaches.patterns
        default: []
        }
    }

    func covers(_ relativePath: String) -> Bool {
        func matches(_ pattern: String) -> Bool {
            fnmatch(pattern, relativePath, FNM_PATHNAME | FNM_PERIOD | FNM_CASEFOLD) == 0
        }
        return patterns.contains(where: matches) && !exclusions.contains(where: matches)
    }
}

public struct CleanupItem: Identifiable, Hashable, Sendable {
    public let relativePath: String
    public let size: Int64
    /// Name of the running app that owns this item. It can't be cleaned until that app quits.
    public let inUseBy: String?
    public var id: String { relativePath }
}

public struct CleanupGroup: Identifiable, Sendable {
    public let kind: CleanupKind
    public let items: [CleanupItem]
    public var id: CleanupKind { kind }
    public var size: Int64 { items.reduce(0) { $0 + $1.size } }
}

public struct RunningApp: Sendable {
    public let name: String, bundleID: String
    public init(name: String, bundleID: String) { self.name = name; self.bundleID = bundleID }

    func owns(_ relativePath: String) -> Bool {
        let parts = relativePath.split(separator: "/")
        if parts.contains(where: { part in
            part.caseInsensitiveCompare(name) == .orderedSame
                || !bundleID.isEmpty && part.range(of: bundleID, options: [.caseInsensitive, .anchored]) != nil
        }) { return true }
        // "Google Chrome" keeps its cache in "Google/Chrome".
        func plain(_ text: String) -> String { text.lowercased().filter(\.isLetter) }
        return plain(name).count >= 8 && plain(relativePath).contains(plain(name))
    }
}

public struct RemovalFailure: Sendable {
    public let path: String, reason: String
}

public struct RemovalResult: Sendable {
    public var removed: [String] = []
    /// What each item is called in the Trash, which renames items whose names collide.
    public var trashedNames: [String: String] = [:]
    public var failures: [RemovalFailure] = []
}

public struct Cleaner: Sendable {
    public let home: URL
    /// Returns where the item ended up.
    private let moveToTrash: @Sendable (URL) throws -> URL?

    public init(home: URL, moveToTrash: @escaping @Sendable (URL) throws -> URL? = Cleaner.systemTrash) {
        self.home = home.resolvingSymlinksInPath()
        self.moveToTrash = moveToTrash
    }

    public static let systemTrash: @Sendable (URL) throws -> URL? = { url in
        var result: NSURL?
        try FileManager.default.trashItem(at: url, resultingItemURL: &result)
        return result as URL?
    }

    /// Finds what can be cleared now. `size` looks an item up in the last scan; items it doesn't know are too small to list.
    public func groups(running: [RunningApp], size: (String) -> Int64?) -> [CleanupGroup] {
        CleanupKind.allCases.map { kind in
            let running = kind == .installers ? [] : running // an open app doesn't need its installer
            let paths = Set(kind.patterns.flatMap(expand)).filter(kind.covers)
            return CleanupGroup(kind: kind, items: paths.compactMap { path in
                size(path).map { CleanupItem(relativePath: path, size: $0, inUseBy: running.first { $0.owns(path) }?.name) }
            }.sorted { ($0.size, $1.relativePath) > ($1.size, $0.relativePath) })
        }
    }

    /// Moves items to the Trash. Every path is checked against the list again right before it moves.
    public func clean(_ paths: [String]) -> RemovalResult {
        remove(paths, with: moveToTrash) { path in
            CleanupKind.allCases.contains { $0.covers(path) } ? nil : "It isn't on TrashBin's list of clearable items."
        }
    }

    /// Moves one of the user's own files to the Trash, if `mayTrash` allows it.
    public func trash(_ paths: [String]) -> RemovalResult {
        remove(paths, with: moveToTrash) { Self.mayTrash($0) ? nil : "TrashBin only moves your own files, not app or system files." }
    }

    /// Permanently deletes these items, which must be directly inside the Trash.
    public func emptyTrash(_ names: [String]) -> RemovalResult {
        remove(names.map { ".Trash/\($0)" }, with: { try FileManager.default.removeItem(at: $0); return nil }) { path in
            path.split(separator: "/").count == 2 ? nil : "It isn't in the Trash."
        }
    }

    /// nil when TrashBin isn't allowed to look inside the Trash.
    public func trashContents() -> [String]? {
        try? FileManager.default.contentsOfDirectory(atPath: home.appending(path: ".Trash").path).filter { $0 != ".DS_Store" }
    }

    /// Personal files only: nothing hidden, in ~/Library, inside a package, a media library, or a standard home folder itself.
    public static func mayTrash(_ relativePath: String) -> Bool {
        let parts = relativePath.split(separator: "/").map(String.init)
        guard let first = parts.first, let last = parts.last, !parts.contains(".."), !parts.contains(where: { $0.hasPrefix(".") }) else { return false }
        let standard: Set = ["Applications", "Desktop", "Documents", "Downloads", "Movies", "Music", "Pictures", "Public"]
        return first != "Library" && !(parts.count == 1 && standard.contains(first))
            && !parts.dropLast().contains(where: Classifier.isPackage) && !Classifier.isLibraryPackage(last)
    }

    private func remove(_ paths: [String], with action: (URL) throws -> URL?, objection: (String) -> String?) -> RemovalResult {
        var result = RemovalResult()
        for path in paths {
            let url = home.appending(path: path)
            if path.split(separator: "/").contains("..") {
                result.failures.append(RemovalFailure(path: path, reason: "The path isn't valid."))
            } else if let reason = objection(path) {
                result.failures.append(RemovalFailure(path: path, reason: reason))
            } else if !isInside(url) {
                result.failures.append(RemovalFailure(path: path, reason: "Its folder is a link to somewhere else."))
            } else {
                do {
                    result.trashedNames[path] = try action(url)?.lastPathComponent
                    result.removed.append(path)
                } catch {
                    result.failures.append(RemovalFailure(path: path, reason: error.localizedDescription))
                }
            }
        }
        return result
    }

    /// False when any folder above the item is a symbolic link, which could lead out of the expected place.
    private func isInside(_ url: URL) -> Bool {
        let parent = url.deletingLastPathComponent()
        guard let real = realpath(parent.path, nil), let homeReal = realpath(home.path, nil) else { return false }
        defer { free(real); free(homeReal) }
        let expected = String(cString: homeReal) + parent.path.dropFirst(home.path.count)
        return String(cString: real) == (expected.hasSuffix("/") ? String(expected.dropLast()) : expected)
    }

    private func expand(_ pattern: String) -> [String] {
        pattern.split(separator: "/").reduce([""]) { bases, component in
            bases.flatMap { base -> [String] in
                let folder = home.appending(path: base)
                func join(_ name: String) -> String { base.isEmpty ? name : "\(base)/\(name)" }
                guard component.contains("*") else {
                    let path = join(String(component))
                    return access(home.appending(path: path).path, F_OK) == 0 ? [path] : []
                }
                let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
                return names.filter { fnmatch(String(component), $0, FNM_PERIOD | FNM_CASEFOLD) == 0 }.map(join)
            }
        }
    }
}
