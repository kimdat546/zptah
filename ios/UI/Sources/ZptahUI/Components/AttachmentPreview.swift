import ImageIO
import SwiftUI

/// Draws a picture held as bytes, never larger than asked: the full picture is not kept in memory.
enum PictureData {
    /// `nil` when the bytes are not a picture the phone can draw.
    static func image(_ data: Data, maxSide: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: maxSide,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    /// How large it is as shown, read from its first bytes. `nil` when it is not a picture the phone can draw.
    static func size(_ data: Data) -> CGSize? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let read = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = read[kCGImagePropertyPixelWidth] as? Double, let height = read[kCGImagePropertyPixelHeight] as? Double, width > 0, height > 0 else { return nil }
        // Lying on its side.
        return (read[kCGImagePropertyOrientation] as? Int ?? 1) >= 5 ? CGSize(width: height, height: width) : CGSize(width: width, height: height)
    }

    static func decode(_ data: Data, maxSide: Int) async -> CGImage? {
        await Task.detached(priority: .userInitiated) { image(data, maxSide: maxSide) }.value
    }
}

/// The small picture on the chip of an attachment; the picture's icon until it is read, or when it cannot be.
struct AttachmentThumbnail: View {
    let file: ComposerAttachment
    /// The longer side in pixels: the chip's square at three pixels a point, with room for a wide picture.
    static let maxSide = 192
    @State private var image: CGImage?

    var body: some View {
        Group {
            if let image {
                Image(decorative: image, scale: 1).resizable().scaledToFill()
            } else {
                Icon(.image, size: 18).foregroundStyle(Tone.soft)
            }
        }
        .frame(width: 32, height: 32)
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .task(id: file.id) { image = await PictureData.decode(file.data, maxSide: Self.maxSide) }
    }
}

/// An attached picture full screen, before or after it is sent. With more than one, a swipe moves between them.
struct AttachmentPreview: View {
    /// The attached pictures.
    let files: [ComposerAttachment]
    @State var shown: ComposerAttachment.ID
    /// Reads those that are not on the phone, by file, once they are looked at.
    var loads: [ComposerAttachment.ID: () async throws -> Data] = [:]
    /// Where those are.
    var computer = ""
    /// `nil` once it is sent.
    let onRemove: ((ComposerAttachment) -> Void)?
    let onClose: () -> Void

    private var file: ComposerAttachment? { files.first { $0.id == shown } }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                GlassIconButton(icon: .close, label: "Close the preview", action: onClose)
                Text(file.map { HiddenText.name($0.name) } ?? "").type(.headline).lineLimit(1).truncationMode(.middle)
                    .frame(maxWidth: .infinity)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("preview-title")
                Color.clear.frame(width: Metric.touch, height: Metric.touch)
            }
            .padding(.horizontal, Metric.margin)
            .frame(height: 52)
            TabView(selection: $shown) {
                ForEach(files) { file in
                    PreviewPage(file: file, current: file.id == shown, isSent: onRemove == nil, load: loads[file.id], computer: computer).tag(file.id)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: files.count > 1 ? .automatic : .never))
            if let onRemove {
                Button { if let file { onRemove(file) } } label: {
                    HStack(spacing: 8) {
                        Icon(.trash, size: 18)
                        Text("Remove")
                    }
                }
                .buttonStyle(PillButtonStyle(variant: .destructive, height: 50))
                .padding(.horizontal, Metric.margin)
                .padding(.vertical, 12)
                .accessibilityLabel("Remove this picture")
            }
        }
        .background(Tone.background.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .accessibilityAction(.escape, onClose)
    }
}

private struct PreviewPage: View {
    let file: ComposerAttachment
    let current: Bool
    let isSent: Bool
    let load: (() async throws -> Data)?
    let computer: String
    /// Attached photos are scaled to 2048 px; a chosen file can be larger.
    private static let maxSide = 4096
    @State private var image: UIImage?
    @State private var failed = false
    @State private var failure: PictureFailure?
    @State private var tries = 0
    @State private var zoom = ImageZoom()

    var body: some View {
        Group {
            if let image {
                ZoomableImage(image: image, label: file.name, zoom: $zoom)
            } else if let failure {
                VStack(spacing: 24) {
                    EmptyState(icon: .image, title: "Can't show this picture", message: failure.text(computer))
                    if failure.canRetry {
                        Button("Try again") { self.failure = nil; tries += 1 }.buttonStyle(PillButtonStyle(height: 50, fillsWidth: false))
                    }
                }
                .padding(.horizontal, Metric.margin)
            } else if failed {
                EmptyState(icon: .image, title: "Can't show this picture", message: isSent ? "The phone cannot read it." : "The phone cannot read it. It is still attached.")
            } else {
                Spinner(size: 28).foregroundStyle(Tone.muted).accessibilityLabel("Loading the picture")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        // Swiped away, one that is still loading is not waited for.
        .task(id: load == nil ? -1 : current ? tries : -2) {
            guard image == nil else { return }
            var data = file.data
            if let load {
                guard current else { return }
                failure = nil
                do { data = try await load() } catch {
                    if !Task.isCancelled { failure = error as? PictureFailure ?? .offline }
                    return
                }
            }
            if let read = await PictureData.decode(data, maxSide: Self.maxSide) { image = UIImage(cgImage: read) } else { failed = true }
        }
        // Fitted again once it is swiped away.
        .onChange(of: current) { _, now in if !now { zoom = ImageZoom() } }
    }
}
