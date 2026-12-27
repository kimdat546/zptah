import SwiftUI
import UniformTypeIdentifiers

/// The field of the message box. A SwiftUI `TextField` offers Paste for words only, so this is a `UITextView`
/// that also offers it for pictures. It grows with its text up to `maxLines` or the height it is offered, then scrolls.
struct ComposerTextView: UIViewRepresentable {
    @Binding var text: String
    let label: String
    var focus: Binding<Bool>
    /// The text size after Dynamic Type.
    let size: CGFloat
    /// Around the words and inside the view, so a press anywhere on the box reaches the field.
    let insets: UIEdgeInsets
    let lineSpacing: CGFloat
    /// `nil` when the chat takes no files.
    var onPastePictures: (([NSItemProvider]) -> Void)?

    static let maxLines = 6

    func makeUIView(context: Context) -> PasteTextView {
        let view = PasteTextView()
        view.backgroundColor = .clear
        view.textContainer.lineFragmentPadding = 0
        view.isScrollEnabled = false
        view.delegate = context.coordinator
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return view
    }

    func updateUIView(_ view: PasteTextView, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        view.onPastePictures = onPastePictures
        view.accessibilityLabel = label
        view.tintColor = UIColor(Tone.accent)
        view.textContainerInset = insets
        // Words being composed (marked text) are only replaced when they changed from outside, never restyled.
        let restyle = coordinator.size != size && view.markedTextRange == nil
        if restyle || view.text != text {
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineSpacing = lineSpacing
            let attributes: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: size), .foregroundColor: UIColor(Tone.text), .paragraphStyle: paragraph,
            ]
            let selection = view.text == text ? view.selectedRange : nil
            view.attributedText = NSAttributedString(string: text, attributes: attributes)
            view.typingAttributes = attributes
            if let selection { view.selectedRange = selection } else { view.showCursor() }
            view.invalidateIntrinsicContentSize()
            coordinator.size = size
        }
        let wanted = focus.wrappedValue
        if wanted != coordinator.focused {
            coordinator.focused = wanted
            // Not during the update: the responder calls the delegate, which writes state.
            DispatchQueue.main.async {
                if !wanted { view.resignFirstResponder() }
                else if !view.isFirstResponder, !view.becomeFirstResponder() {
                    coordinator.focused = false
                    coordinator.parent.focus.wrappedValue = false
                }
            }
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: PasteTextView, context: Context) -> CGSize? {
        let width = min(proposal.width ?? 320, 10_000)
        let fits = uiView.sizeThatFits(CGSize(width: max(width, 44), height: .greatestFiniteMagnitude)).height
        let lines = CGFloat(Self.maxLines)
        let line = UIFont.systemFont(ofSize: size).lineHeight
        var most = ceil(lines * line + (lines - 1) * lineSpacing + insets.top + insets.bottom)
        // With large text and the keyboard up the lines do not fit between the header and the keyboard: the box takes
        // what there is, one line at least, and scrolls inside it.
        if let offered = proposal.height { most = min(most, max(offered, ceil(line + insets.top + insets.bottom))) }
        uiView.isScrollEnabled = fits > most
        return CGSize(width: width, height: min(fits, most))
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: ComposerTextView
        var focused = false
        var size: CGFloat = 0
        init(_ parent: ComposerTextView) { self.parent = parent }

        func textViewDidChange(_ view: UITextView) {
            view.invalidateIntrinsicContentSize()
            parent.text = view.text
            (view as? PasteTextView)?.showCursor()
        }

        func textViewDidChangeSelection(_ view: UITextView) { (view as? PasteTextView)?.showCursor() }

        func scrollViewWillBeginDragging(_ view: UIScrollView) { (view as? PasteTextView)?.leaveCursor() }

        func textViewDidBeginEditing(_ view: UITextView) {
            focused = true
            if !parent.focus.wrappedValue { parent.focus.wrappedValue = true }
        }

        func textViewDidEndEditing(_ view: UITextView) {
            DispatchQueue.main.async {
                guard !view.isFirstResponder else { return }
                self.focused = false
                self.parent.focus.wrappedValue = false
            }
        }
    }
}

/// Offers the system's Paste for pictures too. The pasteboard is only asked whether it holds one (which iOS
/// answers without asking the user) until Paste is tapped.
final class PasteTextView: UITextView {
    var onPastePictures: (([NSItemProvider]) -> Void)?
    /// The line with the cursor is kept in sight. Not while the user reads further up or down.
    private var holdsCursor = true

    /// The words or the cursor changed: its line is brought into sight, and held there until the user scrolls away.
    func showCursor() {
        holdsCursor = true
        setNeedsLayout()
    }

    func leaveCursor() { holdsCursor = false }

    override func accessibilityScroll(_ direction: UIAccessibilityScrollDirection) -> Bool {
        leaveCursor()
        return super.accessibilityScroll(direction)
    }

    /// iOS scrolls only until the cursor touches the edge of the box, which leaves its line in the margin where nothing
    /// is drawn. Called after every change of the offset or a size, so it also corrects what iOS does later.
    private func keepCursorInsideMargin() {
        guard holdsCursor, isScrollEnabled, let selected = selectedTextRange else { return }
        // The place of words that were not on screen yet is a guess of iOS, corrected once they are laid out.
        if let layout = textLayoutManager { layout.ensureLayout(for: layout.documentRange) }
        // A tap on a misspelt word selects it.
        let cursor = caretRect(for: selected.start).union(caretRect(for: selected.end))
        guard !cursor.isNull, !cursor.isInfinite else { return }
        // A selection larger than the box is followed by iOS, at the end that is being dragged.
        guard selected.isEmpty || cursor.height + textContainerInset.top + textContainerInset.bottom <= bounds.height else { return }
        let lowest = cursor.minY - textContainerInset.top
        let highest = cursor.maxY + textContainerInset.bottom - bounds.height
        // So is the height of them all, which may still be less than where the cursor is.
        let end = max(0, max(contentSize.height - bounds.height, highest))
        let wanted = min(max(0, min(max(contentOffset.y, highest), lowest)), end)
        if abs(wanted - contentOffset.y) > 0.5 { contentOffset.y = wanted }
    }

    /// Once the words scroll, they keep the box's margin at the top and bottom and are not drawn to its edge.
    override func layoutSubviews() {
        super.layoutSubviews()
        keepCursorInsideMargin()
        guard isScrollEnabled else { return layer.mask = nil }
        let mask = layer.mask ?? CALayer()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        mask.backgroundColor = UIColor.black.cgColor
        mask.frame = bounds.inset(by: UIEdgeInsets(top: textContainerInset.top, left: 0, bottom: textContainerInset.bottom, right: 0))
        layer.mask = mask
        CATransaction.commit()
    }

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        if action == #selector(paste(_:)), onPastePictures != nil, UIPasteboard.general.hasImages { return true }
        return super.canPerformAction(action, withSender: sender)
    }

    override func paste(_ sender: Any?) {
        guard let onPastePictures, UIPasteboard.general.hasImages else { return super.paste(sender) }
        let items = UIPasteboard.general.itemProviders
        let pictures = items.filter(Self.isPicture)
        guard !pictures.isEmpty else { return super.paste(sender) }
        onPastePictures(pictures)
        // Words copied as their own item, next to the pictures, are pasted as well.
        if items.contains(where: { !Self.isPicture($0) && $0.canLoadObject(ofClass: NSString.self) }) { super.paste(sender) }
    }

    /// An item lists its forms best first: it is a picture when a picture comes before any text. So a copied
    /// picture that also carries its address is a picture, and copied words with a rendering of them are words.
    static func isPicture(_ item: NSItemProvider) -> Bool {
        let first = item.registeredTypeIdentifiers.lazy.compactMap { UTType($0) }.first { $0.conforms(to: .image) || $0.conforms(to: .text) }
        return first?.conforms(to: .image) == true
    }
}
