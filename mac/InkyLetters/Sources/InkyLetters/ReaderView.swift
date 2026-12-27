import Combine
import InkyLettersCore
import SwiftUI

final class ReaderModel: ObservableObject {
    let reader: VaultReader

    @Published var notes: [NoteSummary] = []
    @Published var selectedPath: String?
    @Published var content = ""
    @Published var readError: String?
    @Published var loadError: String?
    @Published var query = ""
    @Published var status: AgentStatus?

    init(reader: VaultReader = VaultReader(root: VaultReader.defaultRoot)) {
        self.reader = reader
    }

    var visibleNotes: [NoteSummary] {
        VaultReader.filter(notes, query: query)
    }

    func run() async {
        reloadNotes()
        while !Task.isCancelled {
            status = AgentStatus.load(from: AgentStatus.defaultStatusURL)
            try? await Task.sleep(nanoseconds: 1_000_000_000)
        }
    }

    func reloadNotes() {
        do {
            notes = try reader.listNotes()
            loadError = nil
            if let selectedPath, !notes.contains(where: { $0.path == selectedPath }) {
                select(nil)
            }
        } catch {
            loadError = error.localizedDescription
        }
    }

    func select(_ path: String?) {
        selectedPath = path
        guard let path else {
            content = ""
            readError = nil
            return
        }
        do {
            content = try reader.readNote(path: path)
            readError = nil
        } catch {
            content = ""
            readError = error.localizedDescription
        }
    }
}

struct ReaderView: View {
    @ObservedObject var model: ReaderModel

    var body: some View {
        VStack(spacing: 0) {
            header
            Rectangle().fill(Color.inkRule).frame(height: 1)
            HStack(spacing: 0) {
                sidebar
                Rectangle().fill(Color.inkRule).frame(width: 1)
                detail
            }
        }
        .background(Color.inkBg)
        .foregroundStyle(Color.inkText)
        .task { await model.run() }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Text("Inky Letters")
                .font(.system(size: 17, weight: .semibold, design: .serif))
                .foregroundStyle(Color.inkAccent)
            Spacer()
            HStack(spacing: 6) {
                Circle()
                    .fill(dotColor)
                    .frame(width: 8, height: 8)
                Text(model.status?.summary ?? "Agent not running")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.inkDim)
            }
            .help(statusHelp)
        }
        .padding(.horizontal, 16)
        .frame(height: 44)
        .background(Color.inkRaised)
    }

    private var dotColor: Color {
        guard let status = model.status else { return Color.inkFaint }
        if status.isWarning { return Color.inkAlert }
        if status.paused == true { return Color.inkDim }
        return Color.inkOk
    }

    private var statusHelp: String {
        if let error = model.status?.last_error, !error.isEmpty {
            return error
        }
        return "Reading \(model.reader.root.path); synced by inkagent"
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                Text("NOTES")
                    .font(.system(size: 11, weight: .semibold))
                    .tracking(0.8)
                    .foregroundStyle(Color.inkFaint)
                TextField("Search notes", text: $model.query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .background(Color.inkField)
                    .overlay(
                        RoundedRectangle(cornerRadius: 7)
                            .stroke(Color.inkRule, lineWidth: 1)
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 7))
                Text("\(model.visibleNotes.count) \(model.visibleNotes.count == 1 ? "note" : "notes")")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.inkFaint)
            }
            .padding(.horizontal, 14)
            .padding(.top, 14)
            .padding(.bottom, 10)

            if let loadError = model.loadError {
                Text(loadError)
                    .font(.caption)
                    .foregroundStyle(Color.inkAlert)
                    .padding(.horizontal, 14)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(model.visibleNotes) { note in
                            NoteRow(note: note, selected: model.selectedPath == note.path)
                                .contentShape(Rectangle())
                                .onTapGesture { model.select(note.path) }
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.bottom, 12)
                }
            }
        }
        .frame(width: 280)
        .background(Color.inkSunk)
    }

    @ViewBuilder
    private var detail: some View {
        if let path = model.selectedPath {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(VaultReader.title(for: path))
                        .font(.system(size: 22, weight: .semibold, design: .serif))
                        .foregroundStyle(Color.inkText)
                    Text(path)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(Color.inkFaint)
                }
                .padding(.horizontal, 32)
                .padding(.top, 22)
                .padding(.bottom, 12)
                Rectangle().fill(Color.inkRule).frame(height: 1)
                if let readError = model.readError {
                    Text(readError)
                        .font(.system(size: 13))
                        .foregroundStyle(Color.inkAlert)
                        .padding(24)
                } else {
                    ScrollView {
                        Text(markdownText(model.content))
                            .tint(Color.inkAccent)
                            .font(.system(size: 17, design: .serif))
                            .lineSpacing(6)
                            .foregroundStyle(Color.inkText)
                            .textSelection(.enabled)
                            .frame(maxWidth: 680, alignment: .leading)
                            .padding(.horizontal, 32)
                            .padding(.vertical, 24)
                            .frame(maxWidth: .infinity)
                    }
                }
            }
        } else {
            VStack(spacing: 8) {
                Image(systemName: "doc.text")
                    .font(.system(size: 28))
                    .foregroundStyle(Color.inkFaint)
                Text("Choose a note to read")
                    .font(.system(size: 17, design: .serif))
                    .foregroundStyle(Color.inkDim)
                Text(model.reader.root.path)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(Color.inkFaint)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func markdownText(_ raw: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(
            interpretedSyntax: .inlineOnlyPreservingWhitespace
        )
        return (try? AttributedString(markdown: raw, options: options)) ?? AttributedString(raw)
    }
}

private struct NoteRow: View {
    let note: NoteSummary
    let selected: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(note.title)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(selected ? Color.inkAccent : Color.inkText)
                .lineLimit(1)
            Text(note.folder)
                .font(.system(size: 11))
                .foregroundStyle(Color.inkFaint)
                .lineLimit(1)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 7)
                .fill(selected ? Color.inkAccent.opacity(0.16) : Color.clear)
        )
    }
}
