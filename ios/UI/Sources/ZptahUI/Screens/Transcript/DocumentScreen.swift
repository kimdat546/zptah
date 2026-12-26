import SwiftUI

/// S31 Document reader.
struct DocumentScreen: View {
    let store: AppStore
    let ref: DocumentRef
    @State private var content: DocumentContent?
    @State private var problem: ReadProblem?

    var body: some View {
        Page(title: HiddenText.name(ref.title), subtitle: subtitle, action: markdown.map { text in (.share, "Share the document", { share(text) }) }) {
            if let content {
                if let tree = content.tree {
                    VisualView(node: tree, onEvent: nil)
                } else if let notice = content.notice {
                    Text(notice).type(.body, Tone.muted)
                } else {
                    MarkdownView(text: content.markdown, color: Tone.soft).padding(.top, 4)
                    if !content.files.isEmpty {
                        RowGroup(content.files, id: \.path) { file in
                            ListRow(icon: file.path.hasSuffix(".md") ? .file : .code, title: file.path, value: file.stat, trailing: .chevron)
                        }
                        .padding(.top, 16)
                    }
                }
            } else if let problem {
                ReadFailure(store: store, key: "read/document", title: "Could not load this document", icon: .note, problem: problem, read: load)
            } else {
                Spinner(size: 28).foregroundStyle(Tone.muted).frame(maxWidth: .infinity).padding(.top, 80).accessibilityLabel("Loading the document")
            }
        } footer: {
            if content != nil {
                Button("Reply about this document") { store.reply("About “\(ref.title)”: ", in: ref.chat) }
                    .buttonStyle(PillButtonStyle(variant: .secondary, height: 50))
                    .padding(.horizontal, Metric.margin)
                    .padding(.bottom, -4)
                    .background(alignment: .bottom) { BottomFade(height: 88).ignoresSafeArea(edges: .bottom) }
            }
        }
        .task { await load() }
    }

    private func load() async {
        do {
            guard let backend = store.transcript else { throw BackendError("No computer is connected") }
            content = try await backend.document(ref)
        } catch { problem = ReadProblem(error) ?? problem }
    }

    private var markdown: String? { content.flatMap { $0.markdown.isEmpty ? nil : $0.markdown } }

    private func share(_ text: String) {
        if let url = ShareFile.url(name: "\(ref.title).md", data: Data(text.utf8)) { ImageScreen.share(url) }
    }

    private var subtitle: String? {
        let parts = [ref.byline, content?.readMinutes.map { "\($0) min read" }].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}
