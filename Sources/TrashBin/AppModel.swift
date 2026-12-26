import SwiftUI
import TrashBinCore

typealias DiskSpaceInfo = DiskSpace

struct LargeFile: Identifiable {
    let node: Node
    let name: String, folder: String
    let size: Int64
    let lastOpened: Date?
    var id: ObjectIdentifier { ObjectIdentifier(node) }
    /// Sorts files with no recorded date as the oldest.
    var openedOrder: Date { lastOpened ?? .distantPast }
}

struct Notice: Equatable {
    let id = UUID()
    let message: String
    var offersEmptyTrash = false
    var failures: [String] = []
}

/// A list of exact items waiting for the user's yes.
struct Confirmation: Identifiable {
    enum Action { case clean, trash, emptyTrash }
    struct Item: Identifiable { let id: String; let name: String; let size: Int64 }
    let id = UUID()
    let action: Action
    let items: [Item]
    var size: Int64 { items.reduce(0) { $0 + $1.size } }
}

@MainActor @Observable
final class AppModel {
    enum Phase { case welcome, scanning, ready }

    private(set) var phase = Phase.welcome
    var screen = Screen.overview

    private(set) var progress = ScanProgress()
    private(set) var space: DiskSpace
    private(set) var root: Node?
    private(set) var summary: Snapshot?
    private(set) var baseline: Snapshot?
    /// The folder Explore is showing.
    var folder: Node?

    private(set) var groups: [CleanupGroup] = []
    var selection: Set<String> = []
    private(set) var largeFiles: [LargeFile] = []
    /// nil when macOS won't let TrashBin look inside the Trash.
    private(set) var trash: [Confirmation.Item]?

    var notice: Notice?
    var confirmation: Confirmation?
    private(set) var isWorking = false

    private let scanRoot: String
    private let homePath: String
    private let isDemo: Bool
    private let cleaner: Cleaner
    private var history: History
    private var scanTask: Task<Void, Never>?

    init() {
        // For tests and screenshots: a stand-in disk with a made-up home, so the real one is never touched.
        if let demo = ProcessInfo.processInfo.environment["TRASHBIN_DEMO_ROOT"] {
            isDemo = true
            scanRoot = demo
            homePath = "Users/alex"
            let home = URL(filePath: demo).appending(path: homePath), trash = home.appending(path: ".Trash")
            cleaner = Cleaner(home: home) { url in
                let target = trash.appending(path: url.lastPathComponent)
                try FileManager.default.moveItem(at: url, to: target)
                return target
            }
            history = History(file: URL(filePath: demo).appending(path: ".history.json"))
        } else {
            isDemo = false
            scanRoot = "/System/Volumes/Data"
            let home = FileManager.default.homeDirectoryForCurrentUser
            homePath = String(home.path.dropFirst())
            cleaner = Cleaner(home: home)
            history = History(file: .applicationSupportDirectory.appending(path: "TrashBin/history.json"))
        }
        space = isDemo ? DiskSpace(demoHolding: 0) : DiskSpace(root: scanRoot)
    }

    private func measureSpace() -> DiskSpace {
        isDemo ? DiskSpace(demoHolding: root?.size ?? 0) : DiskSpace(root: scanRoot)
    }

    // MARK: Scanning

    var hasFullDiskAccess: Bool { isDemo || FullDiskAccess.isOn }

    var progressShare: Double { space.volumeUsed > 0 ? min(1, Double(progress.bytes) / Double(space.volumeUsed)) : 0 }

    func start() {
        if phase == .welcome, scanTask == nil, hasFullDiskAccess { scan() }
    }

    func scan() {
        guard phase != .scanning, !isWorking else { return }
        phase = .scanning
        notice = nil
        progress = ScanProgress()
        space = measureSpace()
        let scanner = Scanner(root: scanRoot, countsClaimedSize: isDemo)
        scanTask = Task {
            let ticker = Task {
                while !Task.isCancelled {
                    progress = scanner.progress
                    try? await Task.sleep(for: .milliseconds(100))
                }
            }
            let result = await scanner.run()
            ticker.cancel()
            guard let result else { phase = root == nil ? .welcome : .ready; return }
            root = result.root
            folder = result.root.find(homePath) ?? result.root
            space = measureSpace()
            // Without Full Disk Access whole folders are missing, so comparing would show growth that never happened.
            let isComplete = hasFullDiskAccess
            baseline = isComplete ? history.baseline(for: .now) : nil
            // History is a convenience: a full disk mustn't stop the user from cleaning it.
            if isComplete { try? history.add(Snapshot(root: result.root, space: space)) }
            await refresh(selectSafeItems: true)
            phase = .ready
        }
    }

    func stopScan() { scanTask?.cancel() }

    private func refresh(selectSafeItems: Bool) async {
        guard let root else { return }
        space = measureSpace()
        summary = Snapshot(root: root, space: space)
        let running = NSWorkspace.shared.runningApplications.map { RunningApp(name: $0.localizedName ?? "", bundleID: $0.bundleIdentifier ?? "") }
        let cleaner = cleaner, home = root.find(homePath), scanRoot = scanRoot, isDemo = isDemo
        (groups, trash, largeFiles) = await Task.detached {
            let groups = cleaner.groups(running: running) { home?.find($0)?.size }.filter { !$0.items.isEmpty }
            let trash = cleaner.trashContents()?.map { name in
                Confirmation.Item(id: name, name: name, size: home?.find(".Trash/\(name)")?.size ?? 0)
            }.sorted { $0.size > $1.size }
            let files = root.largeFiles(minimum: 100_000_000).prefix(300).map { node in
                let url = Self.url(of: node, scanRoot: scanRoot, isDemo: isDemo)
                let item = MDItemCreateWithURL(nil, url as CFURL)
                return LargeFile(
                    node: node, name: node.name, folder: url.deletingLastPathComponent().path, size: node.size,
                    lastOpened: item.flatMap { MDItemCopyAttribute($0, kMDItemLastUsedDate) as? Date }
                )
            }
            return (groups, trash, files)
        }.value
        let available = Set(groups.flatMap(\.items).filter { $0.inUseBy == nil }.map(\.id))
        selection = selectSafeItems
            ? available.intersection(groups.filter(\.kind.isSafe).flatMap(\.items).map(\.id))
            : selection.intersection(available)
    }

    // MARK: Explore

    func explore(_ node: Node) {
        folder = node.canOpen ? node : node.parent
        screen = .explore
    }

    func openEnclosingFolder() {
        if let parent = folder?.parent { folder = parent }
    }

    func url(of node: Node) -> URL { Self.url(of: node, scanRoot: scanRoot, isDemo: isDemo) }

    /// The path people know: /Users/me rather than /System/Volumes/Data/Users/me.
    nonisolated private static func url(of node: Node, scanRoot: String, isDemo: Bool) -> URL {
        let short = "/" + node.relativePath
        return URL(filePath: !isDemo && FileManager.default.fileExists(atPath: short) ? short : scanRoot + short)
    }

    func displayPath(_ node: Node) -> String {
        let path = "/" + node.relativePath
        return path.hasPrefix("/\(homePath)/") ? "~" + path.dropFirst(homePath.count + 1) : path
    }

    func reveal(_ node: Node) { NSWorkspace.shared.activateFileViewerSelecting([url(of: node)]) }

    func icon(_ node: Node) -> NSImage { NSWorkspace.shared.icon(forFile: url(of: node).path) }

    // MARK: Full Disk Access

    func openPrivacySettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!)
    }

    /// From a scan that was done without access, back to the screen that turns it on.
    func setUpAccess() {
        guard phase == .ready, !isWorking else { return }
        if hasFullDiskAccess { scan() } else { phase = .welcome }
    }

    func continueWithoutAccess() {
        if root == nil { scan() } else { phase = .ready }
    }

    func relaunch() {
        let options = NSWorkspace.OpenConfiguration()
        options.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: options) { _, error in
            if error == nil { Task { @MainActor in NSApp.terminate(nil) } }
        }
    }

    // MARK: Removing

    var safeSize: Int64 {
        groups.filter(\.kind.isSafe).flatMap(\.items).filter { $0.inUseBy == nil }.reduce(0) { $0 + $1.size }
    }

    var selectedItems: [CleanupItem] { groups.flatMap(\.items).filter { selection.contains($0.id) } }

    private func homeRelativePath(_ node: Node) -> String? {
        let path = node.relativePath
        return path.hasPrefix(homePath + "/") ? String(path.dropFirst(homePath.count + 1)) : nil
    }

    func mayTrash(_ node: Node) -> Bool { homeRelativePath(node).map(Cleaner.mayTrash) ?? false }

    func askToClean() {
        confirmation = Confirmation(action: .clean, items: selectedItems.map { .init(id: $0.id, name: $0.displayName, size: $0.size) })
    }

    func askToTrash(_ nodes: [Node]) {
        let items = nodes.filter(mayTrash).compactMap { node in homeRelativePath(node).map { Confirmation.Item(id: $0, name: node.name, size: node.size) } }
        if !items.isEmpty { confirmation = Confirmation(action: .trash, items: items) }
    }

    func askToEmptyTrash() {
        if let trash, !trash.isEmpty { confirmation = Confirmation(action: .emptyTrash, items: trash) }
    }

    func openTrashInFinder() { NSWorkspace.shared.open(cleaner.home.appending(path: ".Trash")) }

    func perform(_ confirmation: Confirmation) {
        guard !isWorking, let home = root?.find(homePath) else { return }
        isWorking = true
        notice = nil
        let cleaner = cleaner, paths = confirmation.items.map(\.id), sizes = Dictionary(uniqueKeysWithValues: confirmation.items.map { ($0.id, $0.size) })
        Task {
            let freeBefore = measureSpace().free
            let result = await Task.detached {
                switch confirmation.action {
                case .clean: cleaner.clean(paths)
                case .trash: cleaner.trash(paths)
                case .emptyTrash: cleaner.emptyTrash(paths)
                }
            }.value

            let bin = home.childFolder(named: ".Trash")
            for path in result.removed {
                guard let node = home.find(path) else { continue }
                if let folder, folder.ancestors.contains(where: { $0 === node }) { self.folder = node.parent }
                if confirmation.action == .emptyTrash { node.remove() } else { node.move(into: bin, as: .caches, renamed: result.trashedNames[path]) }
            }
            // APFS reports freed blocks a moment after the files are gone.
            if confirmation.action == .emptyTrash { try? await Task.sleep(for: .seconds(2)) }
            await refresh(selectSafeItems: false)

            let failures = result.failures.map { "\($0.path): \($0.reason)" }
            if confirmation.action == .emptyTrash {
                let removed = result.removed.reduce(0) { $0 + (sizes[($1 as NSString).lastPathComponent] ?? 0) }
                let gained = max(0, space.free - freeBefore)
                let isHeld = gained < removed / 10 * 8
                notice = Notice(
                    message: "Deleted \(removed.bytes). Free space went up by \(gained.bytes)."
                        + (isHeld ? " macOS can hold the rest in Time Machine snapshots for up to a day, or other copies may share it." : ""),
                    failures: failures
                )
            } else {
                let moved = result.removed.reduce(0) { $0 + (sizes[$1] ?? 0) }
                notice = Notice(
                    message: moved > 0 ? "Moved \(moved.bytes) to the Trash. Empty the Trash to get the space back." : "Nothing was moved.",
                    offersEmptyTrash: moved > 0, failures: failures
                )
            }
            isWorking = false
        }
    }
}

extension CleanupItem {
    /// The app's real name where the folder is named after its bundle identifier.
    @MainActor var displayName: String {
        let parts = relativePath.split(separator: "/").map(String.init)
        let last = parts.last ?? relativePath
        func appName(_ id: String) -> String? {
            NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)?.deletingPathExtension().lastPathComponent
        }
        if relativePath.hasPrefix("Library/Application Support/"), parts.count > 3 { return "\(parts[2]) \(last.lowercased())" }
        if relativePath.hasPrefix("Library/Containers/") { return appName(parts[2]) ?? parts[2] }
        if relativePath.hasPrefix("Library/Caches/Google/") { return "Google \(last)" }
        if relativePath.hasPrefix(".npm/") { return "npm \(last == "_npx" ? "one-off tools" : "downloads")" }
        if let hidden = parts.first, hidden != ".cache", hidden.hasPrefix(".") { return hidden.dropFirst().capitalized }
        if last.hasSuffix(".ShipIt") { return "\(appName(String(last.dropLast(7))) ?? last) updates" }
        return appName(last) ?? last
    }
}

extension BinaryInteger {
    var bytes: String { Int64(self).formatted(.byteCount(style: .file, spellsOutZero: false)) }
}

extension DiskSpace {
    var usedShare: Double { total > 0 ? Double(used) / Double(total) : 0 }
    var isLow: Bool { total > 0 && usedShare > 0.9 }
}
