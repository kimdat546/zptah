import SwiftUI

/// Markdown as the app draws it, in a chat and in the document reader.
struct MarkdownView: View {
    let text: String
    /// The reader sets the body softer than a chat does.
    var color: Color = Tone.text
    var onDiagram: ((String) -> Void)?
    /// A chat opens files and asks about addresses its own way. Without one, this view asks about web addresses itself,
    /// and nothing else opens: no caller can hand a link to iOS unasked.
    @Environment(\.linkOpener) private var opener
    @Environment(\.linkCopied) private var copied
    @State private var link: MarkdownLink?

    var body: some View {
        let content = MarkdownContent.of(text)
        let blocks = content.blocks
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { index, block in
                view(block, content).padding(.top, index == 0 ? 0 : Self.space(before: block, after: blocks[index - 1]))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .environment(\.openURL, OpenURLAction { url in
            if let opener { opener(url) } else if MarkdownLink.isWeb(url) { link = MarkdownLink(id: url) }
            return .handled
        })
        .bottomSheet(item: $link, height: { ChatSheetView.height(.link($0.id)) }) { shown in
            LinkSheet(url: shown.id, onDone: { link = nil }, onCopied: copied)
        }
    }

    @ViewBuilder private func view(_ block: MarkdownBlock, _ content: MarkdownContent) -> some View {
        switch block {
        case .heading(let level, let text):
            Text(content.inline(text, files: opener != nil)).type(level <= 2 ? .title : .headline).textSelection(.enabled)
                .accessibilityAddTraits(.isHeader)
        case .paragraph(let text):
            Text(content.inline(text, files: opener != nil)).type(.body, color).textSelection(.enabled)
        case .item(let marker, let depth, let text):
            HStack(alignment: marker == "•" ? .top : .firstTextBaseline, spacing: 11) {
                if marker == "•" {
                    // The design draws the bullet as a small dot in the middle of the first line.
                    Circle().fill(Tone.muted).frame(width: 5, height: 5).padding(.top, 9).accessibilityHidden(true)
                } else {
                    Text(marker).type(.body, Tone.muted)
                }
                Text(content.inline(text, files: opener != nil)).type(.body, color).textSelection(.enabled)
            }
            .padding(.leading, 4 + CGFloat(depth) * 16)
        case .code(let language, let code):
            if language == "mermaid", let onDiagram {
                OpenCard(icon: .diagram, title: "Diagram", note: "Tap to open") { onDiagram(code) }
            } else {
                CodeBlock(text: code)
            }
        case .quote(let text):
            HStack(spacing: 10) {
                Capsule().fill(Tone.rail).frame(width: 3)
                Text(content.inline(text, files: opener != nil)).type(.body, Tone.muted).textSelection(.enabled)
            }
            .fixedSize(horizontal: false, vertical: true)
        case .table(let rows):
            MarkdownTable(rows: rows, content: content, files: opener != nil, color: color)
        case .rule:
            Rectangle().fill(Tone.border).frame(height: 1)
        }
    }

    private static func space(before block: MarkdownBlock, after previous: MarkdownBlock) -> CGFloat {
        switch (previous, block) {
        case (_, .heading): 18
        case (.item, .item), (.heading, .item): 8
        case (.item, .code), (.paragraph, .code): 16
        default: 10
        }
    }
}

/// A table. Each cell that can be selected costs a view of its own, which made chats with long tables slow to open: a long
/// one gets them at the first tap on it.
struct MarkdownTable: View {
    static let mostCells = 40
    let rows: [[String]]
    let content: MarkdownContent
    let files: Bool
    let color: Color
    @State private var tapped = false

    static func isSmall(_ rows: [[String]]) -> Bool { rows.reduce(0) { $0 + $1.count } <= mostCells }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            if tapped || Self.isSmall(rows) {
                grid.textSelection(.enabled)
            } else {
                grid.contentShape(Rectangle()).onTapGesture { tapped = true }
            }
        }
        .background(Tone.surface, in: RoundedRectangle(cornerRadius: Metric.wellRadius, style: .continuous))
    }

    private var grid: some View {
        Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
            ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                GridRow {
                    ForEach(Array(row.enumerated()), id: \.offset) { _, cell in
                        Text(content.inline(cell, files: files)).type(index == 0 ? .metaMedium : .meta, index == 0 ? Tone.muted : color)
                    }
                }
                if index == 0 { Rectangle().fill(Tone.border).frame(height: 1).gridCellUnsizedAxes(.horizontal) }
            }
        }
        .padding(12)
    }
}

/// An address a Markdown text asks to open.
struct MarkdownLink: Identifiable, Equatable {
    let id: URL

    /// The schemes that may be opened at all, in chats and everywhere else.
    static func isWeb(_ url: URL) -> Bool { ["http", "https"].contains(url.scheme?.lowercased()) }
}

extension EnvironmentValues {
    @Entry var linkOpener: ((URL) -> Void)?
    @Entry var linkCopied: () -> Void = {}
}
