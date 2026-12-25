import SwiftUI
import UniformTypeIdentifiers

/// The field of the message box. A SwiftUI `TextField` offers Paste for words only, so this is a `UITextView`
/// that also offers it for pictures. It grows with its text up to `maxLines`, then scrolls.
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
            if let selection { view.selectedRange = selection }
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
        let most = ceil(lines * UIFont.systemFont(ofSize: size).lineHeight + (lines - 1) * lineSpacing + insets.top + insets.bottom)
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
        }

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

    /// Once the words scroll, they keep the box's margin at the top and bottom and are not drawn to its edge.
    override func layoutSubviews() {
        super.layoutSubviews()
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
