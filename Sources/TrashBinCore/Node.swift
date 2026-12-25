import Foundation

/// One folder, package or file in a finished scan. Children are sorted largest first.
/// Mutated only on the main actor once the scan has handed it over.
public final class Node: Identifiable, @unchecked Sendable {
    public private(set) var name: String
    public let isDirectory: Bool
    public private(set) weak var parent: Node?
    /// Bytes on disk, one lane per `Category`.
    public private(set) var sizes: SIMD8<Int64>
    public private(set) var fileCount: Int
    public private(set) var children: [Node]

    init(name: String, isDirectory: Bool, sizes: SIMD8<Int64>, fileCount: Int, children: [Node] = []) {
        self.name = name
        self.isDirectory = isDirectory
        self.sizes = sizes
        self.fileCount = fileCount
        self.children = children.sorted { $0.size > $1.size }
        for child in children { child.parent = self }
    }

    public var size: Int64 { sizes.wrappedSum() }
    public subscript(category: Category) -> Int64 { sizes[category.rawValue] }

    /// The category that takes up most of this node.
    public var category: Category {
        Category.allCases.max { sizes[$0.rawValue] < sizes[$1.rawValue] }!
    }

    /// Apps, photo libraries and the like: folders that Finder shows as one item.
    public var isPackage: Bool { isDirectory && Classifier.isPackage(name) }
    public var canOpen: Bool { isDirectory && !isPackage && !children.isEmpty }

    /// Space used by items too small to get a node of their own.
    public var smallItemsSize: Int64 { size - children.reduce(0) { $0 + $1.size } }

    public var ancestors: [Node] {
        var list = [self]
        while let parent = list[0].parent { list.insert(parent, at: 0) }
        return list
    }

    /// Path below the scan root, without a leading slash.
    public var relativePath: String { ancestors.dropFirst().map(\.name).joined(separator: "/") }

    public func find(_ relativePath: String) -> Node? {
        relativePath.split(separator: "/").reduce(self) { node, name in
            node?.children.first { $0.name == name }
        }
    }

    /// Files and packages of at least `minimum` bytes, largest first.
    public func largeFiles(minimum: Int64) -> [Node] {
        var found: [Node] = [], stack = [self]
        while let node = stack.popLast() {
            if !node.isDirectory || node.isPackage { found.append(node) }
            else { stack += node.children.filter { $0.size >= minimum } }
        }
        return found.sorted { $0.size > $1.size }
    }

    /// The folders that explain where the space went. Containers that say little by name
    /// ("Users", a home, its Library) give way to what is inside, as does any folder that is mostly one other folder.
    public func biggestItems(_ count: Int) -> [Node] {
        func saysLittle(_ node: Node) -> Bool {
            node.canOpen && (node.ancestors.count <= 3 && node.name != "Applications" || node.name == "Library"
                || node.children[0].canOpen && node.children[0].size > node.size / 2)
        }
        var items = children
        while let index = items.prefix(count).firstIndex(where: saysLittle) {
            let opened = items.remove(at: index)
            items = (items + opened.children).sorted { $0.size > $1.size }
        }
        return Array(items.prefix(count))
    }

    /// Takes this node out of the tree and corrects every total above it.
    public func remove() {
        guard let oldParent = parent else { return }
        for node in oldParent.ancestors { node.sizes &-= sizes; node.fileCount -= fileCount }
        oldParent.children.removeAll { $0 === self }
        parent = nil
    }

    /// Moves this node into `folder`, counting it as `category` from then on.
    public func move(into folder: Node, as category: Category, renamed newName: String? = nil) {
        remove()
        name = newName ?? name
        recategorize(category)
        parent = folder
        for node in folder.ancestors { node.sizes &+= sizes; node.fileCount += fileCount }
        folder.children.append(self)
        folder.children.sort { $0.size > $1.size }
    }

    public func childFolder(named name: String) -> Node {
        if let child = children.first(where: { $0.name == name }) { return child }
        let child = Node(name: name, isDirectory: true, sizes: .zero, fileCount: 0)
        child.parent = self
        children.append(child)
        return child
    }

    private func recategorize(_ category: Category) {
        var moved = SIMD8<Int64>.zero
        moved[category.rawValue] = size
        sizes = moved
        for child in children { child.recategorize(category) }
    }
}
