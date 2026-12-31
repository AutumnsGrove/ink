import Foundation
import InkyLettersCore

// Times the launch load path against a vault. Prints counts and milliseconds only, never note content.
//   swift run -c release InkBench <vault> [runs]
let args = CommandLine.arguments
guard args.count > 1 else {
    print("usage: InkBench <vault> [runs]")
    exit(2)
}
let reader = VaultReader(root: URL(fileURLWithPath: args[1], isDirectory: true))
let runs = args.count > 2 ? Int(args[2]) ?? 7 : 7

func measure(_ name: String, _ body: () -> Void) {
    var samples: [Double] = []
    for _ in 0..<runs {
        let start = DispatchTime.now().uptimeNanoseconds
        body()
        samples.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6)
    }
    samples.sort()
    let label = name.padding(toLength: 22, withPad: " ", startingAt: 0)
    print(label + String(format: " median %8.1f ms   min %8.1f ms", samples[samples.count / 2], samples[0]))
}

var notes: [NoteSummary] = []
measure("listNotes") { notes = (try? reader.listNotes()) ?? [] }
print("notes: \(notes.count)")
let cache = FileManager.default.temporaryDirectory.appendingPathComponent("inkbench-\(getpid()).bin")
defer { try? FileManager.default.removeItem(at: cache) }
_ = VaultIndex(root: reader.root, cacheURL: cache).scan()
measure("cached snapshot") { _ = VaultIndex(root: reader.root, cacheURL: cache).snapshot() }
let warm = VaultIndex(root: reader.root, cacheURL: cache)
_ = warm.scan()
measure("unchanged rescan") { _ = warm.scan() }
let texts = notes.compactMap { try? reader.readNote(path: $0.path) }
measure("read all") { for n in notes { _ = try? reader.readNote(path: n.path) } }
measure("tags parse") { for t in texts { _ = TagParser.tags(in: t) } }
measure("links parse") { for t in texts { _ = VaultLinks.parse(t) } }
measure("folder tree") { _ = FolderTree.build(notes: notes) }
measure("tag counts") { _ = TagParser.counts(from: notes) }
measure("resolver + backlinks") {
    let resolver = LinkResolver(notes: notes)
    _ = VaultLinks.backlinks(target: notes.first?.path ?? "", notes: notes, resolver: resolver)
}

// INK_DUMP=<file> writes every parsed field, to diff behaviour between two builds. Local use only.
if let out = ProcessInfo.processInfo.environment["INK_DUMP"] {
    let lines = notes.map { n in
        "\(n.path)|\(n.title)|\(n.folder)|\(n.modifiedAt.timeIntervalSince1970)|\(n.tags)|\(n.aliases)|"
            + n.links.map { "\($0.kind.rawValue):\($0.raw)" }.joined(separator: ",")
    }
    try? lines.joined(separator: "\n").write(toFile: out, atomically: true, encoding: .utf8)
}
