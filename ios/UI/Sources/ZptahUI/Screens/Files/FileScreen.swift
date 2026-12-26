import SwiftUI

/// One file, read only: its lines with numbers (S67), or why it does not open (S88).
struct FileScreen: View {
    let store: AppStore
    let ref: ProjectRef
    let path: String
    @State private var content: Loaded<ProjectFile> = .loading

    private var name: String { ProjectPath.name(path) }
    private var folder: String { ProjectPath.folder(content.value?.path ?? path) }

    var body: some View {
        if store.showsStateGallery {
            FileProblemGallery(project: ref.name)
        } else {
            Page(title: HiddenText.name(name), subtitle: folder.isEmpty ? ref.name : HiddenText.name(folder), action: share) {
                switch content {
                case .loading:
                    Spinner(size: 28).foregroundStyle(Tone.muted).frame(maxWidth: .infinity).padding(.top, 80).accessibilityLabel("Loading the file")
                case .failed(let failure):
                    FileProblem(store: store, project: ref.name, path: path, failure: failure) { store.wait("read/file", load) }
                case .value(let file):
                    FileViewer(name: name, file: file, onAdd: store.addsLines(of: file))
                }
            }
            .task(id: path) { await load() }
        }
    }

    /// Hands the file to another app. A file that is only partly here is not handed on as if it were whole.
    private var share: (icon: IconName, label: String, run: () -> Void)? {
        guard let file = content.value, !file.truncated else { return nil }
        return (.download, "Share this file", {
            if let url = ShareFile.url(name: ProjectPath.name(file.path), data: Data(file.text.utf8)) { ImageScreen.share(url) }
        })
    }

    private func load() async {
        guard let backend = store.filesBackend, store.computer.status == .online else {
            content = .failed(.offline)
            return
        }
        do {
            content = .value(try await backend.projectFile(ref, path: path))
        } catch {
            content = .failed(error as? FileFailure ?? .unreadable)
        }
    }
}

extension AppStore {
    /// Names a line of `file` in the chat this page was opened from; `nil` when there is none.
    func addsLines(of file: ProjectFile) -> ((Int) -> Void)? {
        chatTakingSelection.map { chat in { line in self.addToChat(file.path, lines: line...line, in: chat) } }
    }
}

/// The words of a file: its lines, and for Markdown also how it reads.
struct FileViewer: View {
    let name: String
    let file: ProjectFile
    /// "Add to chat" for a line. As on the desktop there is none in the preview, which has no lines to name.
    let onAdd: ((Int) -> Void)?
    @State private var preview: Bool
    @State private var wraps = true

    init(name: String, file: ProjectFile, preview: Bool = false, onAdd: ((Int) -> Void)? = nil) {
        self.name = name
        self.file = file
        self.onAdd = onAdd
        _preview = State(initialValue: preview && Self.isMarkdown(name))
    }

    static func isMarkdown(_ name: String) -> Bool { ["md", "markdown", "mdx"].contains((name as NSString).pathExtension.lowercased()) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if Self.isMarkdown(name) {
                Segmented(options: [("code", "Code"), ("preview", "Preview")], selected: preview ? "preview" : "code") { preview = $0 == "preview" }
                    .padding(.bottom, 14)
            }
            if file.truncated {
                Banner(icon: .warning, title: "Large file", subtitle: "Only the first part is shown.", style: .warning).padding(.bottom, 12)
            }
            if preview {
                MarkdownView(text: file.text)
            } else {
                CodeView(lines: file.lines, wraps: wraps, onAdd: onAdd)
                HStack(spacing: 14) {
                    Icon(.list)
                    Toggle(isOn: $wraps) { Text("Wrap lines").type(.row) }.toggleStyle(PillToggleStyle())
                }
                .padding(.horizontal, 16)
                .frame(minHeight: 54)
                .background(Tone.surface, in: RoundedRectangle(cornerRadius: Metric.groupRadius, style: .continuous))
                .padding(.top, 12)
            }
        }
    }
}
