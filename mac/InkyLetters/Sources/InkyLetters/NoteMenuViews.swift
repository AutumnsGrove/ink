import AppKit
import InkyLettersCore
import SwiftUI

/// One transient notice at the bottom of the window (D137): the web's inverted ink pill with an accent
/// Undo action. It stays until the next notice, an action, or a click on the words.
struct UndoToastView: View {
    let notice: ToastNotice
    let onUndo: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Text(notice.message)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Color.inkBg)
                .contentShape(Rectangle())
                .onTapGesture { onDismiss() }
            if notice.undo != nil {
                Button("Undo") {
                    onUndo()
                }
                .buttonStyle(.plain)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.inkAccentInk)
                .accessibilityLabel("Undo")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Color.inkText)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .shadow(color: Color.black.opacity(0.5), radius: 20, y: 8)
        .accessibilityElement(children: .contain)
    }
}

/// The note menu popover under the `⋯` button (D137): Rename, Send to slip box (hidden once the note
/// carries the `fleeting` tag), History, a hairline, Delete note in alert.
struct NoteMenuPopover: View {
    @ObservedObject var model: ReaderModel

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            row(icon: "pencil", title: "Rename") { model.startRename() }
            if model.canSendToSlipBox {
                row(icon: "tray", title: "Send to slip box") { model.sendToSlipBox() }
            }
            row(icon: "clock.arrow.circlepath", title: "History") { model.openHistory() }
            Rectangle()
                .fill(Color.inkRule)
                .frame(height: 1)
                .padding(.horizontal, 4)
                .padding(.vertical, 4)
            row(icon: "trash", title: "Delete note", danger: true) { model.askDeleteNote() }
        }
        .padding(6)
        .frame(width: 236)
        .background(Color.inkRaised)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(Color.inkRuleStrong, lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.55), radius: 25, y: 10)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Note actions")
    }

    private func row(icon: String, title: String, danger: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: icon)
                    .font(.system(size: 12))
                    .foregroundStyle(danger ? Color.inkAlert : Color.inkDim)
                    .frame(width: 16)
                Text(title)
                    .font(.system(size: 13))
                    .foregroundStyle(danger ? Color.inkAlert : Color.inkText)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// The delete confirmation (D137), web parity: one dialog, Cancel and the alert Delete note.
struct DeleteNoteDialog: View {
    let title: String
    let onCancel: () -> Void
    let onDelete: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Delete \(title)?")
                .font(.system(size: 17, weight: .semibold, design: .serif))
                .foregroundStyle(Color.inkText)
                .lineLimit(3)
            Text("It moves to the app's trash on this Mac, and you can undo right after.")
                .font(.system(size: 13))
                .foregroundStyle(Color.inkDim)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                Button(action: onCancel) {
                    Text("Cancel")
                        .font(.system(size: 12.5))
                        .foregroundStyle(Color.inkDim)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background(Color.inkSunk)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8)
                                .stroke(Color.inkRuleStrong, lineWidth: 1)
                        )
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
                Button(action: onDelete) {
                    Text("Delete note")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(Color.inkSunk)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background(RoundedRectangle(cornerRadius: 8).fill(Color.inkAlert))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Delete note")
            }
            .padding(.top, 8)
        }
        .padding(18)
        .frame(width: 380, alignment: .leading)
        .background(Color.inkRaised)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(Color.inkRuleStrong, lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.6), radius: 40, y: 16)
        .accessibilityAddTraits(.isModal)
    }
}

/// The rename field in the note header (D137): a plain NSTextField focused on appear, Enter submits and
/// Escape cancels through the delegate, so the header's keyboard hint is true.
struct RenameTitleField: NSViewRepresentable {
    @Binding var text: String
    let onSubmit: () -> Void
    let onCancel: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField()
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.isEditable = true
        field.isSelectable = true
        field.usesSingleLineMode = true
        field.lineBreakMode = .byTruncatingTail
        field.textColor = NSColor(Color.inkText)
        field.font = RenameTitleField.serifFont(22)
        field.delegate = context.coordinator
        field.stringValue = text
        DispatchQueue.main.async { [weak field] in
            guard let field, let window = field.window else { return }
            window.makeFirstResponder(field)
            if let editor = window.fieldEditor(true, for: field) as? NSTextView {
                let length = (field.stringValue as NSString).length
                editor.selectedRange = NSRange(location: length, length: 0)
            }
        }
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.parent = self
        if field.stringValue != text, field.currentEditor() == nil {
            field.stringValue = text
        }
    }

    static func serifFont(_ size: CGFloat) -> NSFont {
        let base = NSFont.systemFont(ofSize: size, weight: .semibold)
        if let descriptor = base.fontDescriptor.withDesign(.serif),
           let serif = NSFont(descriptor: descriptor, size: size) {
            return serif
        }
        return base
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: RenameTitleField

        init(_ parent: RenameTitleField) {
            self.parent = parent
        }

        func controlTextDidChange(_ obj: Notification) {
            guard let field = obj.object as? NSTextField else { return }
            if parent.text != field.stringValue {
                parent.text = field.stringValue
            }
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            if commandSelector == #selector(NSResponder.insertNewline(_:)) {
                parent.onSubmit()
                return true
            }
            if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
                parent.onCancel()
                return true
            }
            return false
        }
    }
}

/// The History slide-over (D137): the same 380 pt panel shape as the Links slide-over. Rows carry the
/// web's exact labels (`formatWhen`, `versionKindLabel`, `deviceLabel`); the head version says it is
/// current, an older selected version shows its line diff against the one before it and Restore with
/// the accent confirm banner. Reads the server the agent mirrors with; offline it shows the web's line.
struct HistoryPanelView: View {
    @ObservedObject var model: ReaderModel

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    content
                }
                .padding(.horizontal, 14)
                .padding(.top, 14)
                .padding(.bottom, 18)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .background(Color.inkRaised)
        .overlay(alignment: .leading) {
            Rectangle().fill(Color.inkRuleStrong).frame(width: 1)
        }
        .shadow(color: Color.black.opacity(0.45), radius: 22, x: -8, y: 0)
        .accessibilityAddTraits(.isModal)
    }

    private var header: some View {
        HStack {
            Text("History")
                .font(.system(size: 16, weight: .semibold, design: .serif))
                .foregroundStyle(Color.inkText)
            Spacer()
            Button {
                model.closeHistory()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Color.inkFaint)
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close history")
        }
        .padding(.leading, 16)
        .padding(.trailing, 12)
        .padding(.vertical, 12)
        .overlay(alignment: .bottom) {
            Rectangle().fill(Color.inkRule).frame(height: 1)
        }
    }

    @ViewBuilder
    private var content: some View {
        Text("Every save is a version. Restoring writes a new version on top of today; nothing leaves history.")
            .font(.system(size: 12.5))
            .foregroundStyle(Color.inkDim)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.bottom, 12)
        if model.versionsLoading {
            quiet("Loading versions...")
        } else if let error = model.versionsError {
            quiet(error)
        } else if model.versions.isEmpty {
            quiet("No versions yet.")
        } else {
            sectionHeader("Versions (\(model.versions.count))")
            VStack(spacing: 2) {
                ForEach(model.versions, id: \.id) { row in
                    versionRow(row)
                }
            }
            if let selected = model.versions.first(where: { $0.id == model.versionSel }) {
                selectedChanges(selected)
                restoreControls(selected)
            }
        }
    }

    private func quiet(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12.5))
            .foregroundStyle(Color.inkFaint)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, 6)
    }

    private func sectionHeader(_ title: String, trailing: String? = nil) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title.uppercased())
                .font(.system(size: 11, weight: .semibold))
                .tracking(0.77)
                .foregroundStyle(Color.inkFaint)
            Spacer(minLength: 0)
            if let trailing {
                Text(trailing)
                    .font(.system(size: 11.5))
                    .foregroundStyle(Color.inkFaint)
            }
        }
        .padding(.top, 14)
        .padding(.bottom, 6)
    }

    private func versionRow(_ row: VersionRow) -> some View {
        let selected = model.versionSel == row.id
        let when = VersionHistory.formatWhen(tsMs: row.ts)
        let kind = VersionHistory.kindLabel(row.kind)
        let device = VersionHistory.deviceLabel(
            row.device,
            selfId: model.historySelfId,
            selfName: model.historySelfName
        )
        return Button {
            model.selectVersion(row.id)
        } label: {
            HStack(alignment: .top, spacing: 8) {
                Circle()
                    .fill(selected ? Color.inkAccent : Color.inkRuleStrong)
                    .frame(width: 6, height: 6)
                    .padding(.top, 5)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 7) {
                        Text(when)
                            .font(.system(size: 13, weight: selected ? .medium : .semibold))
                            .foregroundStyle(selected ? Color.inkAccent : Color.inkText)
                        Text(kind)
                            .font(.system(size: 11))
                            .foregroundStyle(Color.inkFaint)
                    }
                    Text(device)
                        .font(.system(size: 11))
                        .foregroundStyle(Color.inkFaint)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 7)
                    .fill(selected ? Color.inkAccentSoft : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder
    private func selectedChanges(_ selected: VersionRow) -> some View {
        let summary: String = {
            if model.versionDiffLoading { return "Loading..." }
            let counts = VersionHistory.diffCounts(model.versionDiff)
            return VersionHistory.summary(kind: selected.kind, added: counts.added, removed: counts.removed)
        }()
        sectionHeader("Changes in this version", trailing: summary)
        if model.versionDiffLoading {
            diffBox { quiet("Loading the diff...") }
        } else if model.versionDiff.isEmpty {
            diffBox { quiet("No line changes in this version.") }
        } else {
            diffBox {
                ForEach(Array(model.versionDiff.enumerated()), id: \.offset) { _, line in
                    diffRow(line)
                }
            }
        }
    }

    private func diffBox<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.inkSunk)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(Color.inkRule, lineWidth: 1)
        )
    }

    private func diffRow(_ line: VersionHistory.DiffLine) -> some View {
        Text(line.mark == .gap ? "…" : (line.mark == .eq ? line.text : "\(line.mark.rawValue)\(line.text)"))
            .font(.system(size: 12.5, design: .monospaced))
            .foregroundStyle(diffColor(line.mark))
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
            .background(diffBackground(line.mark))
            .accessibilityLabel(line.mark == .gap ? "collapsed lines" : line.text)
    }

    private func diffColor(_ mark: VersionHistory.DiffMark) -> Color {
        switch mark {
        case .add: return Color.inkOk
        case .del: return Color.inkAlert
        case .eq: return Color.inkDim
        case .gap: return Color.inkFaint
        }
    }

    private func diffBackground(_ mark: VersionHistory.DiffMark) -> Color {
        switch mark {
        case .add: return Color.inkOk.opacity(0.13)
        case .del: return Color.inkAlertSoft
        default: return Color.clear
        }
    }

    @ViewBuilder
    private func restoreControls(_ selected: VersionRow) -> some View {
        let isHead = model.versions.first?.id == selected.id
        if isHead {
            Text("This is the current version.")
                .font(.system(size: 12.5))
                .foregroundStyle(Color.inkFaint)
                .padding(.top, 14)
        } else if model.restoreAskId == selected.id {
            restoreBanner(selected)
        } else {
            Button {
                model.askRestore(selected.id)
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.counterclockwise")
                        .font(.system(size: 11))
                    Text("Restore this version")
                        .font(.system(size: 12.5))
                }
                .foregroundStyle(Color.inkDim)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color.inkSunk)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(Color.inkRuleStrong, lineWidth: 1)
                )
            }
            .buttonStyle(.plain)
            .padding(.top, 14)
        }
    }

    private func restoreBanner(_ selected: VersionRow) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Restore \(VersionHistory.formatWhen(tsMs: selected.ts))?")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.inkText)
                Text("This writes a new version on top of today. Nothing is removed from history.")
                    .font(.system(size: 12.5))
                    .foregroundStyle(Color.inkDim)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 8) {
                Button {
                    model.restoreVersion(selected.id)
                } label: {
                    Text("Restore")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(Color.inkAccentInk)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background(RoundedRectangle(cornerRadius: 8).fill(Color.inkAccent))
                }
                .buttonStyle(.plain)
                Button {
                    model.cancelRestore()
                } label: {
                    Text("Cancel")
                        .font(.system(size: 12.5))
                        .foregroundStyle(Color.inkDim)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background(Color.inkSunk)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8)
                                .stroke(Color.inkRuleStrong, lineWidth: 1)
                        )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.inkAccentSoft)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(Color.inkAccentLine, lineWidth: 1)
        )
        .padding(.top, 14)
    }
}
