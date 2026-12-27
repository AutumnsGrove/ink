import Foundation

/// The vault root's display name, matching the web Folders tab.
public let topLevelFolderName = "(top level)"

/// One folder row in the Folders tab: its own notes and child folders, with a branch count.
public struct FolderNode: Identifiable, Hashable, Sendable {
    public let path: String
    public let name: String
    public let depth: Int
    public let notes: [NoteSummary]
    public let children: [FolderNode]
    public let count: Int

    public var id: String { path }
}

/// One row to draw in the folded/unfolded folder tree.
public enum FolderRow: Identifiable, Hashable, Sendable {
    case folder(FolderNode, depth: Int, open: Bool)
    case note(NoteSummary, depth: Int)

    public var id: String {
        switch self {
        case .folder(let node, _, _): return "f:\(node.path)"
        case .note(let note, _): return "n:\(note.path)"
        }
    }
}

/// Builds and flattens the Folders tab tree with the web's rules (D96, D103): top-level rows first, each
/// closed until opened, child folders and own notes shown when open, and the branch count on every row.
public enum FolderTree {
    public static func build(notes: [NoteSummary]) -> [FolderNode] {
        final class MutableNode {
            let path: String
            var notes: [NoteSummary] = []
            var children: [String: MutableNode] = [:]
            init(path: String) { self.path = path }
        }
        var nodes: [String: MutableNode] = [:]

        func ensure(_ path: String) {
            if nodes[path] != nil { return }
            let node = MutableNode(path: path)
            nodes[path] = node
            if !path.isEmpty, let slash = path.lastIndex(of: "/") {
                let parent = String(path[..<slash])
                ensure(parent)
                nodes[parent]?.children[path] = node
            }
        }

        for note in notes {
            let folder = folderPath(note.path)
            ensure(folder)
            nodes[folder]?.notes.append(note)
        }

        func finish(_ node: MutableNode) -> FolderNode {
            let children = node.children.values
                .map(finish)
                .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            let own = node.notes.sorted {
                $0.title.localizedStandardCompare($1.title) == .orderedAscending
            }
            return FolderNode(
                path: node.path,
                name: node.path.isEmpty ? topLevelFolderName : String(node.path.split(separator: "/").last ?? ""),
                depth: node.path.isEmpty ? 0 : node.path.split(separator: "/").count - 1,
                notes: own,
                children: children,
                count: own.count + children.reduce(0) { $0 + $1.count }
            )
        }

        let top = nodes.values.filter { $0.path.isEmpty || !$0.path.contains("/") }
        let root = top.filter(\.path.isEmpty).map(finish)
        let folders = top.filter { !$0.path.isEmpty }
            .sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
            .map(finish)
        return root + folders
    }

    /// Flattens the tree into visible rows for the set of open folder paths.
    public static func rows(tree: [FolderNode], open: Set<String>) -> [FolderRow] {
        var out: [FolderRow] = []
        func append(_ node: FolderNode) {
            let isOpen = open.contains(node.path)
            out.append(.folder(node, depth: node.depth, open: isOpen))
            guard isOpen else { return }
            for child in node.children { append(child) }
            for note in node.notes { out.append(.note(note, depth: node.depth)) }
        }
        for node in tree { append(node) }
        return out
    }

    /// The folder path of a note: empty string for root-level notes.
    public static func folderPath(_ path: String) -> String {
        guard let slash = path.lastIndex(of: "/") else { return "" }
        return String(path[..<slash])
    }
}
