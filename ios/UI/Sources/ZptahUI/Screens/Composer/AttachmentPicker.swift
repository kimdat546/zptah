import AVFoundation
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// The sources of a file: the photo library, the camera and Files.
enum AttachmentSource: Identifiable { case photos, camera, files; var id: Self { self } }

extension View {
    func attachmentPicker(_ source: Binding<AttachmentSource?>, chat: ChatStore) -> some View {
        modifier(AttachmentPicker(source: source, chat: chat))
    }
}

private struct AttachmentPicker: ViewModifier {
    @Binding var source: AttachmentSource?
    let chat: ChatStore
    @State private var picked: [PhotosPickerItem] = []

    func body(content: Content) -> some View {
        content
            .photosPicker(isPresented: showing(.photos), selection: $picked, maxSelectionCount: AttachmentRules.maxFiles, matching: .images)
            .onChange(of: picked) { _, items in
                guard !items.isEmpty else { return }
                picked = []
                Task { await take(items) }
            }
            .fileImporter(isPresented: showing(.files), allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
                if case .success(let urls) = result { Task { await take(urls) } }
            }
            .fullScreenCover(isPresented: showing(.camera)) {
                Camera { image in
                    source = nil
                    if let image { Task { await take(image) } }
                }
                .ignoresSafeArea()
            }
    }

    private func showing(_ kind: AttachmentSource) -> Binding<Bool> {
        Binding(get: { source == kind }, set: { if !$0, source == kind { source = nil } })
    }

    private func add(_ files: [(file: ComposerAttachment, scaled: Bool)]) {
        chat.addPictured(files)
        chat.wantsKeyboard = true
    }

    private func take(_ image: UIImage) async {
        await chat.readFiles(1) {
            await Task.detached(priority: .userInitiated) { ChatStore.photo(image, name: "photo") }.value
        } take: { add([$0]) }
    }

    private func take(_ items: [PhotosPickerItem]) async {
        await chat.addPictures(items.count, unreadable: "A photo could not be read", again: "Choose it again.") {
            var pictures: [(data: Data?, type: UTType?)] = []
            for item in items {
                pictures.append((try? await item.loadTransferable(type: Data.self), item.supportedContentTypes.first))
            }
            return pictures
        }
        chat.wantsKeyboard = true
    }

    private func take(_ urls: [URL]) async {
        await chat.readFiles(urls.count) {
            await Task.detached(priority: .userInitiated) { Self.read(urls) }.value
        } take: { read in
            add(read.files.map { ($0, false) })
            // Before what adding them says, which replaces the notices.
            chat.notices = read.notices + chat.notices
        }
    }

    private nonisolated static func read(_ urls: [URL]) -> (files: [ComposerAttachment], notices: [ComposerNotice]) {
        var files: [ComposerAttachment] = []
        var notices: [ComposerNotice] = []
        for url in urls {
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            // The size is checked before the file is read, so a huge one is never loaded.
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
            if size > AttachmentRules.maxEncodedBytes / 4 * 3 {
                notices.append(ComposerNotice(kind: .tooLarge, title: "\(url.lastPathComponent) is too large", message: "One message can carry about 6 MB."))
                continue
            }
            guard let data = try? Data(contentsOf: url) else {
                notices.append(ComposerNotice(kind: .unreadable, title: "\(url.lastPathComponent) could not be read", message: "Choose it again."))
                continue
            }
            let mime = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
            files.append(ComposerAttachment(name: url.lastPathComponent, mimeType: mime, data: data))
        }
        return (files, notices)
    }
}

/// Pictures as attachments, the same whether they were picked or pasted.
extension ChatStore {
    /// Pasted pictures, or ones taken from another item provider.
    func paste(_ items: [NSItemProvider]) async {
        await addPictures(items.count, unreadable: "A picture could not be read", again: "Copy it again.") {
            var pictures: [(data: Data?, type: UTType?)] = []
            for item in items { pictures.append(await Self.picture(of: item)) }
            return pictures
        }
    }

    /// Reads and prepares pictures away from the screen: a large one takes a second or more.
    func addPictures(_ count: Int, unreadable: String, again: String, _ load: () async -> [(data: Data?, type: UTType?)]) async {
        await readFiles(count) {
            let pictures = await load()
            let held = attachments.count
            return await Task.detached(priority: .userInitiated) { Self.prepared(pictures, after: held) }.value
        } take: { files in
            addPictured(files.compactMap { $0 })
            // After the files: adding them replaces the notices.
            if files.contains(where: { $0 == nil }) { note(ComposerNotice(kind: .unreadable, title: unreadable, message: again)) }
        }
    }

    /// A small picture in a format every provider reads goes as it is; any other becomes a JPEG. `nil` is no picture.
    private nonisolated static func prepared(_ pictures: [(data: Data?, type: UTType?)], after held: Int) -> [(file: ComposerAttachment, scaled: Bool)?] {
        pictures.enumerated().map { index, picture in
            guard let data = picture.data, let image = UIImage(data: data) else { return nil }
            let name = "photo-\(held + index + 1)"
            let pixels = max(image.size.width, image.size.height) * image.scale
            if pixels <= AttachmentRules.maxImageSide, data.count <= AttachmentRules.maxAsIsBytes, let type = picture.type, [.png, .jpeg, .gif, .webP].contains(type), let mime = type.preferredMIMEType {
                return (ComposerAttachment(name: "\(name).\(type.preferredFilenameExtension ?? "jpg")", mimeType: mime, data: data), false)
            }
            return photo(image, name: name)
        }
    }

    fileprivate func addPictured(_ files: [(file: ComposerAttachment, scaled: Bool)]) {
        add(files.map(\.file))
        info = files.contains { $0.scaled } ? "Photo scaled to \(Int(AttachmentRules.maxImageSide)) px" : nil
    }

    private nonisolated static func picture(of item: NSItemProvider) async -> (data: Data?, type: UTType?) {
        for identifier in item.registeredTypeIdentifiers {
            guard let type = UTType(identifier), type.conforms(to: .image) else { continue }
            let data: Data? = await withCheckedContinuation { done in
                _ = item.loadDataRepresentation(forTypeIdentifier: identifier) { data, _ in done.resume(returning: data) }
            }
            if let data, UIImage(data: data) != nil { return (data, type) }
        }
        return (nil, nil)
    }

    /// A picture at most 2048 px on its longer side, as JPEG.
    fileprivate nonisolated static func photo(_ image: UIImage, name: String) -> (file: ComposerAttachment, scaled: Bool) {
        let width = image.size.width * image.scale
        let height = image.size.height * image.scale
        let size = AttachmentRules.scaled(width: width, height: height)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let target = CGSize(width: size.width, height: size.height)
        let data = UIGraphicsImageRenderer(size: target, format: format).jpegData(withCompressionQuality: 0.85) { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
        return (ComposerAttachment(name: "\(name).jpg", mimeType: "image/jpeg", data: data), size.width < width.rounded())
    }
}

private struct Camera: UIViewControllerRepresentable {
    let done: (UIImage?) -> Void

    static var isAvailable: Bool { UIImagePickerController.isSourceTypeAvailable(.camera) }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = Self.isAvailable ? .camera : .photoLibrary
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(done: done) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let done: (UIImage?) -> Void
        init(done: @escaping (UIImage?) -> Void) { self.done = done }
        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) { done(info[.originalImage] as? UIImage) }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { done(nil) }
    }
}

/// Whether a camera can be offered, and whether it may be used.
enum CameraAccess {
    @MainActor static var exists: Bool { UIImagePickerController.isSourceTypeAvailable(.camera) }
    static func allowed() async -> Bool { await AVCaptureDevice.requestAccess(for: .video) }
}
