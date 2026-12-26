import SwiftUI

/// A file named in a chat: Markdown as it reads, code and text as lines, or why it does not open.
struct ChatFileScreen: View {
    let store: AppStore
    let ref: FileRef
    @State private var content: Loaded<Opened> = .loading

    private struct Opened: Equatable {
        var kind: FileContent.Kind
        var size: Int
        var data: Data
        var text: ProjectFile?
    }

    var body: some View {
        switch content.value?.kind {
        // A name does not always say what the file is.
        case .image: ImageScreen(store: store, ref: ref)
        case .html: HtmlScreen(store: store, ref: ref)
        default: page
        }
    }

    private var page: some View {
        Page(title: HiddenText.name(ref.name), subtitle: subtitle, action: share) {
            switch content {
            case .loading:
                LoadingRows(computer: store.computer.name)
            case .failed(let failure):
                FileProblem(store: store, project: nil, path: ref.path, failure: failure) { store.wait("read/file", load) }
            case .value(let opened):
                if let file = opened.text {
                    // Text of any length is quick as lines; a very long one is slow to set as Markdown.
                    FileViewer(name: ref.name, file: file, preview: opened.data.count < 200_000, onAdd: store.addsLines(of: file))
                }
            }
        }
        .task(id: ref) { if content.value == nil { await load() } }
    }

    private var subtitle: String? {
        let folder = ProjectPath.folder(ref.path)
        let parts = [folder.isEmpty ? nil : HiddenText.name(folder), content.value.map { Format.bytes($0.size) }].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private var share: (icon: IconName, label: String, run: () -> Void)? {
        guard let opened = content.value else { return nil }
        return (.download, "Share this file", { if let url = ShareFile.url(name: ref.name, data: opened.data) { ImageScreen.share(url) } })
    }

    private func load() async {
        guard let backend = store.transcript, store.computer.status == .online else {
            content = .failed(.offline)
            return
        }
        do {
            let file = try await backend.file(ref, asset: nil)
            let path = ref.path
            let opened = await Task.detached { () -> Opened? in
                switch file.kind {
                case .image, .html: Opened(kind: file.kind, size: file.size, data: Data())
                case .text, .markdown: ProjectFile(named: path, data: file.data).map { Opened(kind: file.kind, size: file.size, data: file.data, text: $0) }
                case .binary: nil
                }
            }.value
            content = opened.map { .value($0) } ?? .failed(.binary)
        } catch is CancellationError {
            // The page was left.
        } catch {
            content = .failed(error as? FileFailure ?? .unreadable)
        }
    }
}
