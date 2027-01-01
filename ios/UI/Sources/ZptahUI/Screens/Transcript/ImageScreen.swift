import SwiftUI

/// S30 Image preview.
struct ImageScreen: View {
    let store: AppStore
    let ref: FileRef
    @State private var image: UIImage?
    @State private var file: FileContent?
    @State private var problem: ReadProblem?
    @State private var zoom = ImageZoom()

    var body: some View {
        Page(title: HiddenText.name(ref.name), subtitle: subtitle, action: file.map { _ in (.download, "Save the image", { share() }) }, scrolls: false) {
            ZStack {
                if let image {
                    ZoomableImage(image: image, label: ref.name, insets: EdgeInsets(top: 33, leading: 59, bottom: 33, trailing: 59), zoom: $zoom)
                } else if let problem {
                    ReadFailure(store: store, key: "read/file", title: "Can't show this image", icon: .image, problem: problem, top: 0, read: load).padding(.horizontal, Metric.margin)
                } else {
                    Spinner(size: 28).foregroundStyle(Tone.muted).accessibilityLabel("Loading the image")
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .background(Tone.sheet)
            .clipShape(RoundedRectangle(cornerRadius: Metric.cardRadius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Metric.cardRadius, style: .continuous).strokeBorder(Tone.border, lineWidth: 1))
            .padding(.top, 2)
            .padding(.bottom, 16)
            if image != nil { toolbar }
        } footer: {
            Color.clear.frame(height: 79)
        }
        .task { await load() }
    }

    private func load() async {
        do {
            guard let backend = store.transcript else { throw BackendError("No computer is connected") }
            let content = try await backend.file(ref, asset: nil)
            guard content.kind == .image, let loaded = UIImage(data: content.data) else {
                problem = ReadProblem("This file is not an image the phone can draw.", canRetry: false)
                return
            }
            file = content
            image = loaded
        } catch { problem = ReadProblem(error) ?? problem }
    }

    private var subtitle: String? { file.map { "\(ref.name) · \(Format.bytes($0.size))" } ?? ref.byline }

    private var toolbar: some View {
        HStack(spacing: 0) {
            tool(.minus, "Zoom out") { zoom.set(zoom.scale / 1.5) }
            tool(.add, "Zoom in") { zoom.set(zoom.scale * 1.5) }
            Button { zoom.set(1) } label: { Text("Fit").type(.label).frame(maxWidth: .infinity, minHeight: 52) }.buttonStyle(PressableStyle())
            Text("\(zoom.percent)%").type(.label, Tone.muted).frame(maxWidth: .infinity)
            if file != nil {
                Button { share() } label: { Icon(.share).frame(maxWidth: .infinity, minHeight: 52).contentShape(Rectangle()) }
                    .foregroundStyle(Tone.text)
                    .accessibilityLabel("Share the image")
            }
        }
        .background(Tone.surface, in: Capsule())
    }

    private func tool(_ icon: IconName, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Icon(icon).frame(maxWidth: .infinity, minHeight: 52).contentShape(Rectangle()) }
            .buttonStyle(PressableStyle())
            .accessibilityLabel(label)
    }

    /// Written for the moment of sharing, and removed when the share sheet closes.
    private func share() {
        if let file, let url = ShareFile.url(name: ref.name, data: file.data) { Self.share(url) }
    }

    /// The file is deleted when the sheet is done with it, unless its page still `keeps` it.
    static func share(_ url: URL, keeps: Bool = false) {
        let controller = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        var top = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow?.rootViewController }.first
        while let presented = top?.presentedViewController { top = presented }
        if !keeps { controller.completionWithItemsHandler = { _, _, _, _ in ShareFile.remove(url) } }
        controller.popoverPresentationController?.sourceView = top?.view
        top?.present(controller, animated: true)
    }
}
