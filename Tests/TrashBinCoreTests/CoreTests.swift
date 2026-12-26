import Foundation
import Testing
@testable import TrashBinCore

/// A throwaway home folder. "Trashing" moves into its own .Trash, so no test touches the real one.
final class DummyHome {
    let url: URL
    let cleaner: Cleaner

    init() throws {
        let home = FileManager.default.temporaryDirectory.appending(path: "TrashBinTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home.appending(path: ".Trash"), withIntermediateDirectories: true)
        url = home.resolvingSymlinksInPath()
        let trash = url.appending(path: ".Trash")
        cleaner = Cleaner(home: url) { item in
            var target = trash.appending(path: item.lastPathComponent), copy = 2
            while FileManager.default.fileExists(atPath: target.path) {
                target = trash.appending(path: "\(item.lastPathComponent) \(copy)")
                copy += 1
            }
            try FileManager.default.moveItem(at: item, to: target)
            return target
        }
    }

    deinit { try? FileManager.default.removeItem(at: url) }

    func write(_ path: String, bytes: Int = 10) throws {
        let file = url.appending(path: path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 1, count: bytes).write(to: file)
    }

    func exists(_ path: String) -> Bool { FileManager.default.fileExists(atPath: url.appending(path: path).path) }

    func paths(_ kind: CleanupKind, running: [RunningApp] = []) -> Set<String> {
        Set(cleaner.groups(running: running) { _ in 1 }.first { $0.kind == kind }!.items.map(\.relativePath))
    }
}

@Suite struct CleanupTests {
    let home = try! DummyHome()

    @Test func findsOnlyListedItems() throws {
        for path in [
            "Library/Caches/com.example.app/data", "Library/Caches/com.apple.Safari/data", "Library/Caches/Google/Chrome/data",
            "Library/Caches/Homebrew/data", "Library/Application Support/Example/Cache/data", "Library/Application Support/Example/settings",
            "Downloads/Setup.DMG", "Downloads/thesis.pdf", ".cache/uv/data", ".cache/models/data", "Library/Logs/app.log",
        ] { try home.write(path) }

        #expect(home.paths(.appCaches) == ["Library/Caches/com.example.app", "Library/Application Support/Example/Cache"])
        #expect(home.paths(.browserCaches) == ["Library/Caches/Google/Chrome"])
        #expect(home.paths(.packageCaches) == ["Library/Caches/Homebrew", ".cache/uv"])
        #expect(home.paths(.toolDownloads) == [".cache/models"])
        #expect(home.paths(.installers) == ["Downloads/Setup.DMG"])
        #expect(home.paths(.logs) == ["Library/Logs/app.log"])
    }

    @Test func noItemBelongsToTwoKinds() throws {
        for kind in CleanupKind.allCases {
            for pattern in kind.patterns { try home.write(pattern.replacingOccurrences(of: "*", with: "x") + "/data") }
        }
        let all = home.cleaner.groups(running: []) { _ in 1 }.flatMap(\.items)
        #expect(Set(all.map(\.id)).count == all.count)
    }

    @Test func movesToTrashAndKeepsEverythingElse() throws {
        try home.write("Library/Caches/com.example.app/data")
        try home.write("Documents/keep.txt")
        let result = home.cleaner.clean(["Library/Caches/com.example.app"])
        #expect(result.removed.count == 1 && result.failures.isEmpty)
        #expect(home.exists(".Trash/com.example.app/data"))
        #expect(home.exists("Library/Caches") && home.exists("Documents/keep.txt"))
    }

    @Test func reportsNewNamesWhenTheTrashRenames() throws {
        let paths = ["Library/Application Support/One/Cache", "Library/Application Support/Two/Cache"]
        for path in paths { try home.write(path + "/data") }
        let result = home.cleaner.clean(paths)
        #expect(result.trashedNames == [paths[0]: "Cache", paths[1]: "Cache 2"])
    }

    @Test(arguments: [
        "Documents/keep.txt", "Library/Caches", "Library", "", ".", "Library/Caches/../../Documents/keep.txt",
        "Library/Caches/com.apple.Safari", "Library/Application Support/Example", "Downloads/keep.pdf", ".Trash", ".ssh",
    ])
    func refusesAnythingOffTheList(path: String) throws {
        for file in ["Documents/keep.txt", "Library/Caches/com.apple.Safari/x", "Library/Application Support/Example/x", "Downloads/keep.pdf", ".ssh/id"] {
            try home.write(file)
        }
        #expect(home.cleaner.clean([path]).removed.isEmpty)
        #expect(home.exists("Documents/keep.txt") && home.exists(".ssh/id") && home.exists("Downloads/keep.pdf"))
    }

    @Test func refusesToFollowLinkedFolders() throws {
        try home.write("Documents/important/keep.txt")
        try FileManager.default.createDirectory(at: home.url.appending(path: "Library"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: home.url.appending(path: "Library/Caches"), withDestinationURL: home.url.appending(path: "Documents"))
        let result = home.cleaner.clean(["Library/Caches/important"])
        #expect(result.removed.isEmpty && result.failures.count == 1)
        #expect(home.exists("Documents/important/keep.txt"))
    }

    @Test func marksItemsOfRunningApps() throws {
        for path in ["Library/Caches/com.example.app.helper/x", "Library/Caches/Google/Chrome/x", "Library/Application Support/Notes Pro/Cache/x", "Library/Caches/other/x"] {
            try home.write(path)
        }
        let running = [RunningApp(name: "Example", bundleID: "com.example.app"), RunningApp(name: "Google Chrome", bundleID: "com.google.Chrome"), RunningApp(name: "Notes Pro", bundleID: "")]
        let items = home.cleaner.groups(running: running) { _ in 1 }.flatMap(\.items)
        #expect(Set(items.filter { $0.inUseBy == nil }.map(\.relativePath)) == ["Library/Caches/other"])
    }

    @Test func emptiesOnlyWhatWasNamedInTheTrash() throws {
        try home.write(".Trash/old/data")
        try home.write(".Trash/new.txt")
        try home.write("Documents/keep.txt")
        let result = home.cleaner.emptyTrash(["old", "../Documents", "a/b"])
        #expect(result.removed == [".Trash/old"] && result.failures.count == 2)
        #expect(home.exists(".Trash/new.txt") && home.exists("Documents/keep.txt"))
    }

    @Test func emptyingTheTrashDoesNotFollowLinks() throws {
        try home.write("Documents/keep.txt")
        try FileManager.default.createSymbolicLink(at: home.url.appending(path: ".Trash/link"), withDestinationURL: home.url.appending(path: "Documents"))
        #expect(home.cleaner.emptyTrash(["link"]).removed.count == 1)
        #expect(home.exists("Documents/keep.txt"))
    }

    @Test func onlyPersonalFilesMayBeTrashed() {
        for path in ["Downloads/a.zip", "Documents/old project", "Movies/clip.mov", "code"] { #expect(Cleaner.mayTrash(path), "\(path)") }
        for path in ["", "Documents", "Library/Mail", ".ssh/id", "Pictures/Photos Library.photoslibrary", "Pictures/Photos Library.photoslibrary/originals/a", "Documents/../Library", "code/.git/x"] {
            #expect(!Cleaner.mayTrash(path), "\(path)")
        }
    }
}

@Suite struct ScannerTests {
    let home = try! DummyHome()

    @Test func addsUpEveryFileOnce() async throws {
        try home.write("Users/me/Documents/big.txt", bytes: 3_000_000)
        try home.write("Users/me/Documents/small.txt", bytes: 5_000)
        try home.write("Users/me/Movies/clip.mov", bytes: 2_000_000)
        try home.write("Users/me/Library/Caches/app/blob", bytes: 1_500_000)
        try FileManager.default.linkItem(at: home.url.appending(path: "Users/me/Documents/big.txt"), to: home.url.appending(path: "Users/me/Documents/same.txt"))
        try FileManager.default.createSymbolicLink(at: home.url.appending(path: "Users/me/loop"), withDestinationURL: home.url)

        let root = try #require(await Scanner(root: home.url.path).run()).root
        func onDisk(_ path: String) throws -> Int64 {
            Int64(try home.url.appending(path: "Users/me/" + path).resourceValues(forKeys: [.totalFileAllocatedSizeKey]).totalFileAllocatedSize!)
        }
        #expect(root[.media] == (try onDisk("Movies/clip.mov")))
        #expect(root[.caches] == (try onDisk("Library/Caches/app/blob")))
        #expect(root[.documents] == (try onDisk("Documents/big.txt") + onDisk("Documents/small.txt")))
        let documents = try #require(root.find("Users/me/Documents"))
        #expect(documents.children.count == 1)
        #expect(documents.smallItemsSize == (try onDisk("Documents/small.txt")))
        #expect(documents.children[0].relativePath.hasPrefix("Users/me/Documents/"))
    }

    @Test func movingANodeKeepsTotalsRight() async throws {
        try home.write("Users/me/Movies/clip.mov", bytes: 2_000_000)
        try home.write("Users/me/Movies/other.mov", bytes: 2_000_000)
        let root = try #require(await Scanner(root: home.url.path).run()).root
        let total = root.size, me = try #require(root.find("Users/me"))
        try #require(root.find("Users/me/Movies/clip.mov")).move(into: me.childFolder(named: ".Trash"), as: .caches)
        #expect(root.size == total && root[.media] == total / 2 && root[.caches] == total / 2)
        #expect(root.find("Users/me/Movies")?.size == total / 2)
        #expect(root.find("Users/me/.Trash/clip.mov") != nil && root.find("Users/me/Movies/clip.mov") == nil)
    }

    @Test(.timeLimit(.minutes(1))) func biggestItemsOpensContainers() async throws {
        try home.write("Users/me/Library/Caches/app/blob", bytes: 3_000_000)
        try home.write("Users/me/Library/Mail/blob", bytes: 2_800_000)
        try home.write("Users/me/Movies/a.mov", bytes: 1_500_000)
        try home.write("Users/me/Movies/b.mov", bytes: 1_400_000)
        let root = try #require(await Scanner(root: home.url.path).run()).root
        #expect(root.biggestItems(5).map(\.relativePath) == ["Users/me/Library/Caches/app", "Users/me/Movies", "Users/me/Library/Mail"])
    }

    @Test func volumeUsageLeavesOutMacOSVolumes() {
        let space = DiskSpace(root: "/System/Volumes/Data")
        #expect(space.volumeUsed > 0 && space.volumeUsed < space.used && space.used < space.total)
    }

    /// 1.0.0 tried a single file that newer macOS versions don't have, so it never noticed the switch.
    @Test func accessCheckCopesWithMissingFiles() throws {
        try home.write("locked")
        try home.write("open")
        let locked = home.url.appending(path: "locked").path, open = home.url.appending(path: "open").path
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: locked)
        #expect(FullDiskAccess.canOpenAny(["/no/such/file", open]))
        #expect(FullDiskAccess.canOpenAny(["/no/such/folder", home.url.path]))
        #expect(!FullDiskAccess.canOpenAny(["/no/such/file", locked]))
    }

    @Test func historyComparesWithAnEarlierDay() async throws {
        try home.write("a", bytes: 10)
        let root = try #require(await Scanner(root: home.url.path).run()).root
        let space = DiskSpace(root: home.url.path), file = home.url.appending(path: "x/history.json"), now = Date.now
        var history = History(file: file)
        for hours in [48.0, 24, 1] { try history.add(Snapshot(date: now.addingTimeInterval(-hours * 3600), root: root, space: space)) }
        let reloaded = History(file: file)
        #expect(reloaded.snapshots.count == 3)
        #expect(abs(reloaded.baseline(for: now)!.date.timeIntervalSince(now) + 24 * 3600) < 1)
    }
}
