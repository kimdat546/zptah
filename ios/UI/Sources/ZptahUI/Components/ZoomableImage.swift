import SwiftUI

/// A picture that is pinched to zoom and, once zoomed, dragged; a double tap fits it again. Shared by the image
/// screen (S30) and the preview of an attachment.
struct ZoomableImage: View {
    let image: UIImage
    let label: String
    var insets = EdgeInsets()
    @Binding var zoom: ImageZoom

    var body: some View {
        Image(uiImage: image).resizable().scaledToFit()
            .padding(insets)
            .scaleEffect(zoom.shown)
            .offset(x: zoom.offset.width + zoom.dragged.width, y: zoom.offset.height + zoom.dragged.height)
            .accessibilityLabel(label)
            .accessibilityValue(zoom.percent > 100 ? "Zoomed to \(zoom.percent)%" : "")
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(MagnifyGesture().onChanged { zoom.pinched = $0.magnification }.onEnded { _ in zoom.set(zoom.shown); zoom.pinched = 1 })
            // Only once zoomed: a fitted picture leaves the drag to what is around it, such as the swipe to the next one.
            .simultaneousGesture(DragGesture().onChanged { zoom.dragged = $0.translation }.onEnded { _ in zoom.drop() }, including: zoom.scale > 1 ? .all : .subviews)
            .onTapGesture(count: 2) { zoom.set(1) }
    }
}

/// How far a picture is zoomed and moved.
struct ImageZoom: Equatable {
    private(set) var scale: CGFloat = 1
    private(set) var offset: CGSize = .zero
    /// The pinch and the drag under way.
    var pinched: CGFloat = 1
    var dragged: CGSize = .zero

    var shown: CGFloat { scale * pinched }
    var percent: Int { Int((shown * 100).rounded()) }

    mutating func set(_ value: CGFloat) {
        scale = min(max(value, 1), 8)
        if scale == 1 { offset = .zero }
    }

    mutating func drop() {
        offset.width += dragged.width
        offset.height += dragged.height
        dragged = .zero
    }
}
