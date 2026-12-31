import InkyLettersCore
import SwiftUI

/// The Links slide-over (D129): a 360 pt panel over the detail column with `Linked from` and `Links out`
/// cards, web parity. Backlink rows open their source note; links-out rows open their target or create a
/// dangling one through the model.
struct LinksPanelView: View {
    @ObservedObject var model: ReaderModel

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    card(title: "Linked from") {
                        if model.backlinks.isEmpty {
                            emptyLine("Nothing links here yet.")
                        } else {
                            ForEach(model.backlinks) { back in
                                LinkPanelRow(
                                    title: back.title,
                                    meta: back.kind.label,
                                    dangling: false
                                ) {
                                    model.select(back.path)
                                }
                            }
                        }
                    }
                    card(title: "Links out") {
                        if model.outgoingLinks.isEmpty {
                            emptyLine("This note links nowhere yet.")
                        } else {
                            ForEach(model.outgoingLinks) { link in
                                let resolved = link.target
                                LinkPanelRow(
                                    title: resolved.map { VaultReader.title(for: $0) } ?? link.raw,
                                    meta: resolved.map { "\(link.kind.label) · \($0)" } ?? "not written yet · click to create",
                                    dangling: resolved == nil
                                ) {
                                    model.followLink(raw: link.raw)
                                }
                            }
                        }
                    }
                }
                .padding(12)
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
            Text("Links")
                .font(.system(size: 16, weight: .semibold, design: .serif))
                .foregroundStyle(Color.inkText)
            Spacer()
            Button {
                model.closeLinksPanel()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Color.inkFaint)
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close links")
        }
        .padding(.leading, 16)
        .padding(.trailing, 12)
        .padding(.vertical, 12)
        .overlay(alignment: .bottom) {
            Rectangle().fill(Color.inkRule).frame(height: 1)
        }
    }

    private func card<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title.uppercased())
                .font(.system(size: 11, weight: .semibold))
                .tracking(0.88)
                .foregroundStyle(Color.inkFaint)
                .padding(.horizontal, 8)
                .padding(.top, 10)
                .padding(.bottom, 6)
            content()
        }
        .padding(.horizontal, 6)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.inkBg)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(Color.inkRule, lineWidth: 1)
        )
    }

    private func emptyLine(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12.5))
            .foregroundStyle(Color.inkFaint)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .padding(.bottom, 4)
    }
}

private struct LinkPanelRow: View {
    let title: String
    let meta: String
    let dangling: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(dangling ? Color.inkDim : Color.inkText)
                    .underline(dangling, pattern: .dash, color: Color.inkFaint)
                    .lineLimit(1)
                Text(meta)
                    .font(.system(size: 11))
                    .foregroundStyle(Color.inkFaint)
                    .lineLimit(1)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
