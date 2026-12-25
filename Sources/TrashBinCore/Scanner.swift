import Foundation

public struct ScanResult: Sendable {
    public let root: Node
    public let unreadableFolders: Int
}

public struct ScanProgress: Sendable {
    public var bytes: Int64 = 0
    public var files = 0
    public var path = ""
    public init() {}
}

/// Measures every file on one volume, using several threads and one bulk system call per folder.
///
/// shortcut: files that are APFS clones of each other each count in full, because macOS has no
/// cheap way to tell which blocks they share. Upgrade with ATTR_CMNEXT_PRIVATESIZE if totals mislead.
public final class Scanner: @unchecked Sendable {
    /// A folder whose contents are still being added up.
    private final class Work {
        let name: String, path: String, relativePath: String
        let parent: Work?
        let category: Category?
        let insidePackage: Bool
        var pending = 1
        var sizes = SIMD8<Int64>.zero
        var fileCount = 0
        var nodes: [Node] = []

        init(name: String, path: String, relativePath: String, parent: Work?, category: Category?, insidePackage: Bool) {
            self.name = name; self.path = path; self.relativePath = relativePath
            self.parent = parent; self.category = category; self.insidePackage = insidePackage
        }
    }

    private struct Listing {
        var sizes = SIMD8<Int64>.zero
        var fileCount = 0
        var nodes: [Node] = []
        var folders: [String] = []
        /// Files with several names (hard links), which must be counted once.
        var linked: [(id: UInt64, node: Node)] = []
    }

    private let rootPath: String
    private let minimumNodeSize: Int64
    private let device: dev_t
    private let sizeAttribute: attrgroup_t

    private let lock = NSCondition()
    // Everything below is guarded by `lock`.
    private var stack: [Work] = []
    private var unread = 0
    private var cancelled = false
    private var seenLinks: Set<UInt64> = []
    private var unreadable = 0
    private var current = ScanProgress()
    private var finished: Node?

    /// `countsClaimedSize` measures what files say they hold instead of the space they use. Only the demo disk wants that.
    public init(root: String, minimumNodeSize: Int64 = 1_000_000, countsClaimedSize: Bool = false) {
        sizeAttribute = attrgroup_t(countsClaimedSize ? ATTR_FILE_TOTALSIZE : ATTR_FILE_ALLOCSIZE)
        rootPath = root
        self.minimumNodeSize = minimumNodeSize
        var info = stat()
        device = stat(root, &info) == 0 ? info.st_dev : 0
    }

    public var progress: ScanProgress { lock.withLock { current } }

    public func cancel() {
        lock.withLock { cancelled = true; lock.broadcast() }
    }

    /// Returns nil when cancelled.
    public func run() async -> ScanResult? {
        // Never download iCloud files just to measure them.
        setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_PROCESS, IOPOL_MATERIALIZE_DATALESS_FILES_OFF)
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async { [self] in
                    lock.withLock {
                        stack = [Work(name: "", path: rootPath, relativePath: "", parent: nil, category: .system, insidePackage: false)]
                        unread = 1
                    }
                    DispatchQueue.concurrentPerform(iterations: min(12, ProcessInfo.processInfo.activeProcessorCount)) { _ in work() }
                    continuation.resume(returning: lock.withLock {
                        finished.map { ScanResult(root: $0, unreadableFolders: unreadable) }
                    })
                }
            }
        } onCancel: { cancel() }
    }

    private func work() {
        let buffer = UnsafeMutableRawBufferPointer.allocate(byteCount: 256 * 1024, alignment: 8)
        defer { buffer.deallocate() }
        lock.lock()
        defer { lock.unlock() }
        while true {
            while stack.isEmpty && unread > 0 && !cancelled { lock.wait() }
            guard !cancelled, let folder = stack.popLast() else { return }
            lock.unlock()
            let listing = autoreleasepool { list(folder, buffer) }
            lock.lock()
            merge(listing, into: folder)
        }
    }

    private func merge(_ listing: Listing?, into folder: Work) {
        unread -= 1
        if let listing {
            folder.sizes &+= listing.sizes
            folder.fileCount += listing.fileCount
            folder.nodes = listing.nodes
            for (id, node) in listing.linked where seenLinks.insert(id).inserted {
                folder.sizes &+= node.sizes
                folder.fileCount += 1
                if node.size >= minimumNodeSize && !folder.insidePackage { folder.nodes.append(node) }
            }
            current.bytes += folder.sizes.wrappedSum()
            current.files += folder.fileCount
            current.path = folder.relativePath
            for name in listing.folders {
                let relativePath = folder.relativePath.isEmpty ? name : "\(folder.relativePath)/\(name)"
                stack.append(Work(
                    name: name, path: "\(folder.path)/\(name)", relativePath: relativePath, parent: folder,
                    category: Classifier.folder(name: name, relativePath: relativePath, inherited: folder.category),
                    insidePackage: folder.insidePackage || Classifier.isPackage(name)
                ))
            }
            folder.pending += listing.folders.count
            unread += listing.folders.count
        }
        if unread == 0 || listing?.folders.isEmpty == false { lock.broadcast() }

        // Roll finished folders up into their parents.
        var next: Work? = folder
        while let done = next {
            done.pending -= 1
            guard done.pending == 0 else { return }
            let isWorthANode = done.parent.map { !$0.insidePackage && done.sizes.wrappedSum() >= minimumNodeSize } ?? true
            if isWorthANode {
                let node = Node(name: done.name, isDirectory: true, sizes: done.sizes, fileCount: done.fileCount, children: done.nodes)
                if let parent = done.parent { parent.nodes.append(node) } else { finished = node }
            }
            if let parent = done.parent {
                parent.sizes &+= done.sizes
                parent.fileCount += done.fileCount
            }
            next = done.parent
        }
    }

    private func list(_ folder: Work, _ buffer: UnsafeMutableRawBufferPointer) -> Listing? {
        let fd = open(folder.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else {
            lock.withLock { unreadable += 1 }
            return nil
        }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_dev == device else { return nil } // another disk mounted here

        var wanted = attrlist()
        wanted.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
        wanted.commonattr = attrgroup_t(ATTR_CMN_RETURNED_ATTRS) | attrgroup_t(ATTR_CMN_NAME) | attrgroup_t(ATTR_CMN_ERROR)
            | attrgroup_t(ATTR_CMN_OBJTYPE) | attrgroup_t(ATTR_CMN_FILEID)
        wanted.fileattr = attrgroup_t(ATTR_FILE_LINKCOUNT) | sizeAttribute

        var listing = Listing()
        while true {
            let count = getattrlistbulk(fd, &wanted, buffer.baseAddress!, buffer.count, UInt64(FSOPT_PACK_INVAL_ATTRS))
            guard count > 0 else { return listing }
            var entry = UnsafeRawPointer(buffer.baseAddress!)
            for _ in 0..<count {
                defer { entry += Int(entry.loadUnaligned(as: UInt32.self)) }
                // Fixed layout: length, returned attributes, error, name, type, file id, link count, size.
                let returned = entry.loadUnaligned(fromByteOffset: 4, as: attribute_set_t.self)
                guard entry.loadUnaligned(fromByteOffset: 24, as: UInt32.self) == 0 else { continue }
                let nameOffset = entry.loadUnaligned(fromByteOffset: 28, as: Int32.self)
                let name = (entry + 28 + Int(nameOffset)).assumingMemoryBound(to: CChar.self)
                let type = entry.loadUnaligned(fromByteOffset: 36, as: UInt32.self)

                if type == VDIR.rawValue {
                    listing.folders.append(String(cString: name))
                    continue
                }
                guard returned.fileattr & sizeAttribute != 0 else { continue }
                let id = entry.loadUnaligned(fromByteOffset: 40, as: UInt64.self)
                let links = entry.loadUnaligned(fromByteOffset: 48, as: UInt32.self)
                let size = entry.loadUnaligned(fromByteOffset: 52, as: Int64.self)
                var sizes = SIMD8<Int64>.zero
                sizes[(folder.category ?? Classifier.file(name: name)).rawValue] = size

                if links > 1 {
                    listing.linked.append((id, Node(name: String(cString: name), isDirectory: false, sizes: sizes, fileCount: 1)))
                    continue
                }
                listing.sizes &+= sizes
                listing.fileCount += 1
                if size >= minimumNodeSize && !folder.insidePackage {
                    listing.nodes.append(Node(name: String(cString: name), isDirectory: false, sizes: sizes, fileCount: 1))
                }
            }
        }
    }
}
