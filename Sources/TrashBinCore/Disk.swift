import Foundation

/// Space on the startup disk, the way macOS counts it.
public struct DiskSpace: Sendable {
    public var total: Int64 = 0
    public var free: Int64 = 0
    /// Extra space macOS can reclaim by itself when it needs to.
    public var purgeable: Int64 = 0
    /// Used by the scanned volume alone. The rest of `used` is macOS's own volumes.
    public var volumeUsed: Int64 = 0
    public var used: Int64 { total - free }

    public init(root: String) {
        let keys: Set<URLResourceKey> = [.volumeTotalCapacityKey, .volumeAvailableCapacityKey, .volumeAvailableCapacityForImportantUsageKey]
        if let values = try? URL(filePath: root).resourceValues(forKeys: keys) {
            total = Int64(values.volumeTotalCapacity ?? 0)
            free = Int64(values.volumeAvailableCapacity ?? 0)
            purgeable = max(0, (values.volumeAvailableCapacityForImportantUsage ?? 0) - free)
        }
        volumeUsed = Self.usedByVolume(at: root) ?? used
    }

    /// statfs counts every volume that shares the disk, so ask for this one alone.
    private static func usedByVolume(at path: String) -> Int64? {
        var wanted = attrlist()
        wanted.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
        wanted.volattr = attrgroup_t(ATTR_VOL_INFO) | attrgroup_t(ATTR_VOL_SPACEUSED)
        return withUnsafeTemporaryAllocation(byteCount: 12, alignment: 8) { buffer in
            guard getattrlist(path, &wanted, buffer.baseAddress!, buffer.count, 0) == 0 else { return nil }
            return buffer.loadUnaligned(fromByteOffset: 4, as: Int64.self) // after the 4-byte length
        }
    }

    /// A made-up 500 GB disk holding `scanned` bytes of demo files.
    public init(demoHolding scanned: Int64) {
        total = 500_000_000_000
        volumeUsed = scanned + 14_000_000_000
        free = total - volumeUsed - 26_000_000_000
    }
}

/// Whether the person has turned on Full Disk Access. macOS has no call for this, so try opening things only that switch unlocks.
/// Trying also puts the app in the System Settings list, ready to be switched on.
public enum FullDiskAccess {
    public static var isOn: Bool {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return canOpenAny(["/Library/Application Support/com.apple.TCC/TCC.db", home + "/Library/Safari", home + "/.Trash"])
    }

    /// One is enough: macOS versions differ in which of these exist.
    static func canOpenAny(_ paths: [String]) -> Bool {
        paths.contains { path in
            let file = open(path, O_RDONLY)
            if file >= 0 { close(file) }
            return file >= 0
        }
    }
}

/// What one scan found, kept so the next one can show what changed.
public struct Snapshot: Codable, Sendable {
    public let date: Date
    public let free: Int64
    /// Bytes per category, in `Category` order.
    public let sizes: [Int64]
    /// Used space the scan couldn't see: Time Machine snapshots and protected folders.
    public let hidden: Int64

    public init(date: Date = .now, root: Node, space: DiskSpace) {
        self.date = date
        free = space.free
        sizes = Category.allCases.map { $0 == .system ? root[$0] + max(0, space.used - space.volumeUsed) : root[$0] }
        hidden = max(0, space.volumeUsed - root.size)
    }

    public subscript(category: Category) -> Int64 { sizes.indices.contains(category.rawValue) ? sizes[category.rawValue] : 0 }
}

public struct History: Sendable {
    let file: URL
    public private(set) var snapshots: [Snapshot]

    public init(file: URL) {
        self.file = file
        snapshots = (try? JSONDecoder().decode([Snapshot].self, from: Data(contentsOf: file))) ?? []
    }

    /// The scan worth comparing with: the latest from at least 12 hours before `date`, else the oldest one.
    public func baseline(for date: Date) -> Snapshot? {
        snapshots.last { $0.date < date.addingTimeInterval(-12 * 3600) } ?? snapshots.first { $0.date < date }
    }

    public mutating func add(_ snapshot: Snapshot) throws {
        snapshots = (snapshots + [snapshot]).suffix(200)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(snapshots).write(to: file, options: .atomic)
    }
}
