import AppKit
import InkyLettersCore
import SwiftUI

/// The Today screen (D112): day header with prev/next pager, Captured today + Body on the left, the month
/// calendar card on the right. Read-only apart from `Add to today` opening capture.
struct DailyView: View {
    @ObservedObject var model: ReaderModel

    var body: some View {
        let date = model.dailyDate ?? model.today.date
        let parts = date.split(separator: "-").compactMap { Int($0) }
        let year = parts.count == 3 ? parts[0] : 2026
        let month = parts.count == 3 ? parts[1] : 1

        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                dayHeader(date)
                Text(Daily.dailyPath(date))
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(Color.inkFaint)
                    .padding(.top, 5)
                    .padding(.bottom, 16)
                HStack(alignment: .top, spacing: 20) {
                    VStack(spacing: 16) {
                        capturedCard
                        bodyCard
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    calendarCard(year: year, month: month, selected: date)
                        .frame(width: 300)
                }
            }
            .padding(.horizontal, 34)
            .padding(.top, 26)
            .padding(.bottom, 40)
            .frame(maxWidth: 960, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .center)
        }
        .background(Color.inkBg)
    }

    private func dayHeader(_ date: String) -> some View {
        HStack(spacing: 10) {
            IconStepButton(systemName: "chevron.left", label: "Previous day", enabled: true) {
                model.openDaily(Daily.addDays(date, -1))
            }
            Text(Daily.formatDayHeading(date))
                .font(.system(size: 22, weight: .semibold, design: .serif))
                .foregroundStyle(Color.inkText)
                .frame(maxWidth: .infinity, alignment: .leading)
            IconStepButton(systemName: "chevron.right", label: "Next day", enabled: date < model.today.date) {
                let next = Daily.addDays(date, 1)
                if next <= model.today.date {
                    model.openDaily(next)
                }
            }
        }
    }

    private var capturedCard: some View {
        let entries = Capture.parseCaptureEntries(model.dailyContent)
        return TodayCard(title: "Captured today") {
            VStack(alignment: .leading, spacing: 10) {
                if entries.isEmpty {
                    Text("No capture lines yet.")
                        .font(.system(size: 13.5))
                        .foregroundStyle(Color.inkFaint)
                } else {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(Array(entries.enumerated()), id: \.offset) { _, entry in
                            HStack(alignment: .firstTextBaseline, spacing: 10) {
                                Text(entry.time)
                                    .font(.system(size: 13.5).monospacedDigit())
                                    .foregroundStyle(Color.inkAccent)
                                    .frame(minWidth: 44, alignment: .leading)
                                Text(entry.text)
                                    .font(.system(size: 13.5))
                                    .foregroundStyle(Color.inkText)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }
                Button {
                    model.openCapture(destination: .today)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "plus")
                            .font(.system(size: 10, weight: .semibold))
                        Text("Add to today")
                            .font(.system(size: 12.5, weight: .semibold))
                    }
                    .foregroundStyle(Color.inkAccentInk)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 7)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.inkAccent))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var bodyCard: some View {
        let body = Capture.bodyAfterFrontmatter(model.dailyContent)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return TodayCard(title: "Body") {
            if body.isEmpty {
                Text("No body yet.")
                    .font(.system(size: 14))
                    .foregroundStyle(Color.inkFaint)
            } else {
                Text(markdownAttributed(body))
                    .tint(Color.inkAccent)
                    .font(.system(size: 15.5, design: .serif))
                    .lineSpacing(6)
                    .foregroundStyle(Color.inkText)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func calendarCard(year: Int, month: Int, selected: String) -> some View {
        let cells = Daily.monthCalendar(year: year, month: month)
        let dates = Daily.journalDates(from: model.notes)
        return TodayCard(title: Daily.monthHeading(year: year, month: month)) {
            VStack(alignment: .leading, spacing: 10) {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 7), spacing: 2) {
                    ForEach(Array(["M", "T", "W", "T", "F", "S", "S"].enumerated()), id: \.offset) { _, label in
                        Text(label)
                            .font(.system(size: 11))
                            .foregroundStyle(Color.inkFaint)
                            .frame(maxWidth: .infinity)
                    }
                    ForEach(Array(cells.enumerated()), id: \.offset) { _, cell in
                        if let date = cell.date, let day = cell.day {
                            CalendarDayButton(
                                day: day,
                                dateLabel: Daily.formatDayHeading(date),
                                hasNote: dates.contains(date),
                                isToday: date == model.today.date,
                                isCurrent: date == selected
                            ) {
                                model.openDaily(date)
                            }
                        } else {
                            Color.clear.frame(maxWidth: .infinity, minHeight: 34)
                        }
                    }
                }
                Text(calendarFootnote)
                    .font(.system(size: 12))
                    .foregroundStyle(Color.inkFaint)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var calendarFootnote: String {
        let start = model.dailySettings.dayStart == 0 ? "midnight" : "\(model.dailySettings.dayStart) am"
        return "A dot means a note exists. Today's file is created on the first write. The day starts at \(start) in your home time zone."
    }
}

private struct TodayCard<Content: View>: View {
    let title: String
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title.uppercased())
                .font(.system(size: 12, weight: .semibold))
                .tracking(0.72)
                .foregroundStyle(Color.inkFaint)
            content()
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.inkRaised)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(Color.inkRule, lineWidth: 1)
        )
    }
}

private struct IconStepButton: View {
    let systemName: String
    let label: String
    let enabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color.inkDim)
                .frame(width: 30, height: 30)
                .background(Color.inkSunk)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(Color.inkRule, lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.45)
        .accessibilityLabel(label)
    }
}

private struct CalendarDayButton: View {
    let day: Int
    let dateLabel: String
    let hasNote: Bool
    let isToday: Bool
    let isCurrent: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text("\(day)")
                .font(.system(size: 13).monospacedDigit())
                .foregroundStyle(isToday ? Color.inkAccent : (hasNote ? Color.inkText : Color.inkDim))
                .frame(maxWidth: .infinity, minHeight: 34)
                .background(
                    RoundedRectangle(cornerRadius: 8)
                        .fill(isToday ? Color.inkAccentSoft : Color.clear)
                )
                .overlay(alignment: .bottom) {
                    if hasNote {
                        Circle()
                            .fill(Color.inkAccent)
                            .frame(width: 4, height: 4)
                            .padding(.bottom, 3)
                    }
                }
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(isCurrent ? Color.inkAccentLine : Color.clear, lineWidth: 1)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(dateLabel)
    }
}

/// The quick capture sheet (D112): centered modal, destination pills, serif writing box, destination line,
/// `⌘↩ sends` hint, Discard and accent Save.
struct CaptureSheetView: View {
    @ObservedObject var model: ReaderModel

    var body: some View {
        VStack(spacing: 0) {
            header
            VStack(alignment: .leading, spacing: 10) {
                writingBox
                metaRow
                if model.captureDestination == .fleeting {
                    Toggle("Also log it in today's journal", isOn: $model.captureAlsoLog)
                        .toggleStyle(.checkbox)
                        .font(.system(size: 12.5))
                        .foregroundStyle(Color.inkDim)
                }
                if let error = model.captureError {
                    Text(error)
                        .font(.system(size: 12.5))
                        .foregroundStyle(Color.inkAlert)
                        .fixedSize(horizontal: false, vertical: true)
                }
                actions
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 16)
        }
        .frame(width: 590)
        .background(Color.inkRaised)
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .stroke(Color.inkRuleStrong, lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.65), radius: 40, x: 0, y: 24)
        .accessibilityAddTraits(.isModal)
    }

    private var header: some View {
        HStack(spacing: 10) {
            Text("Capture")
                .font(.system(size: 17, weight: .semibold, design: .serif))
                .foregroundStyle(Color.inkText)
            HStack(spacing: 2) {
                ForEach(CaptureDestination.allCases, id: \.label) { destination in
                    let active = model.captureDestination == destination
                    Button {
                        model.captureDestination = destination
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: destination == .today ? "clock" : "tray")
                                .font(.system(size: 11))
                            Text(destination.label)
                                .font(.system(size: 12.5))
                        }
                        .foregroundStyle(active ? Color.inkAccent : Color.inkDim)
                        .padding(.horizontal, 9)
                        .frame(minHeight: 30)
                        .background(
                            RoundedRectangle(cornerRadius: 8)
                                .fill(active ? Color.inkAccentSoft : Color.clear)
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(active ? .isSelected : [])
                }
            }
            .padding(2)
            .background(Color.inkSunk)
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .stroke(Color.inkRule, lineWidth: 1)
            )
            Spacer(minLength: 0)
            Button {
                model.closeCapture()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Color.inkFaint)
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close capture")
        }
        .padding(.leading, 16)
        .padding(.trailing, 12)
        .padding(.vertical, 11)
        .overlay(alignment: .bottom) {
            Rectangle().fill(Color.inkRule).frame(height: 1)
        }
    }

    private var writingBox: some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 12).fill(Color.inkSunk)
            if model.captureText.isEmpty {
                Text(placeholder)
                    .font(.system(size: 17, design: .serif))
                    .foregroundStyle(Color.inkFaint)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .allowsHitTesting(false)
            }
            CaptureTextView(text: $model.captureText)
        }
        .frame(height: 132)
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(Color.inkRuleStrong, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .accessibilityLabel("Capture text")
    }

    private var placeholder: String {
        model.captureDestination == .today
            ? "Type a thought. It becomes today's note."
            : "Type a thought. It waits in the slip box."
    }

    private var metaRow: some View {
        HStack(spacing: 8) {
            Image(systemName: model.captureDestination == .today ? "clock" : "tray")
                .font(.system(size: 11))
                .foregroundStyle(Color.inkDim)
            if model.captureDestination == .today {
                Text(model.today.path)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(Color.inkDim)
            } else {
                Text("Inbox, waits in the slip box")
                    .font(.system(size: 12.5))
                    .foregroundStyle(Color.inkDim)
            }
            Spacer(minLength: 0)
        }
        .frame(minHeight: 26)
        .accessibilityElement(children: .combine)
    }

    private var actions: some View {
        HStack(spacing: 8) {
            Text("⌘↩ sends. The day comes from your home time zone.")
                .font(.system(size: 12))
                .foregroundStyle(Color.inkFaint)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button {
                model.requestDiscard()
            } label: {
                Text(model.discardArmed ? "Tap again to discard" : "Discard")
                    .font(.system(size: 12.5))
                    .foregroundStyle(model.discardArmed ? Color.inkAlert : Color.inkDim)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color.inkSunk)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(model.discardArmed ? Color.inkAlert : Color.inkRuleStrong, lineWidth: 1)
                    )
            }
            .buttonStyle(.plain)
            Button {
                model.saveCapture()
            } label: {
                Text("Save")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(Color.inkAccentInk)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 7)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.inkAccent))
            }
            .buttonStyle(.plain)
            .disabled(model.captureText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .opacity(model.captureText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.5 : 1)
            .keyboardShortcut(.return, modifiers: .command)
        }
    }
}

/// The serif writing box: a transparent NSTextView so capture opens focused and Escape/⌘↩ are handled by
/// the app's key monitor like the rest of the shortcut map.
private struct CaptureTextView: NSViewRepresentable {
    @Binding var text: String

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        let textView = FocusTextView()
        textView.delegate = context.coordinator
        textView.isRichText = false
        textView.allowsUndo = true
        textView.drawsBackground = false
        textView.textColor = NSColor(Color.inkText)
        let base = NSFont.systemFont(ofSize: 17)
        if let descriptor = base.fontDescriptor.withDesign(.serif),
           let serif = NSFont(descriptor: descriptor, size: 17) {
            textView.font = serif
        } else {
            textView.font = base
        }
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainerInset = NSSize(width: 14, height: 12)
        textView.textContainer?.lineFragmentPadding = 0
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.string = text
        scroll.documentView = textView
        return scroll
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let textView = scrollView.documentView as? NSTextView else { return }
        if textView.string != text {
            textView.string = text
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: CaptureTextView

        init(_ parent: CaptureTextView) {
            self.parent = parent
        }

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            if parent.text != textView.string {
                parent.text = textView.string
            }
        }
    }
}

private final class FocusTextView: NSTextView {
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        DispatchQueue.main.async { [weak self] in
            guard let self, let window = self.window else { return }
            window.makeFirstResponder(self)
        }
    }
}
