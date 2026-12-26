import SwiftUI
import UIKit

/// "Add to chat" at the front of the menu iOS shows over selected text.
///
/// SwiftUI has no way to add to that menu, and a `UITextView` for each paragraph would make a long chat slow to open. But
/// UIKit builds the menu by asking every responder around the selected text (`buildMenu(with:)`), and the view that holds
/// the selection is a `UITextInput`, so its words can be read. The text itself stays as SwiftUI draws it, and nothing
/// happens before a menu opens. If a version of iOS does either differently, only this one item is missing.
@MainActor
enum SelectionMenu {
    /// What is selected, and the text it is a part of: one paragraph, one line, one block of code.
    struct Selected {
        let words: String
        let all: String
        let view: UIView
    }

    static let title = "Add to chat"
    private static let places = NSHashTable<SelectionPlace.Marker>.weakObjects()

    static func add(_ place: SelectionPlace.Marker) {
        _ = hook
        places.add(place)
    }

    /// SwiftUI makes the window and everything in it, so no class of the app stands between the text and the end of the
    /// chain. The window gets the method instead, and still does what it did before.
    private static let hook: Void = {
        typealias Build = @convention(c) (UIWindow, Selector, any UIMenuBuilder) -> Void
        let name = #selector(UIResponder.buildMenu(with:))
        guard let method = class_getInstanceMethod(UIWindow.self, name) else { return }
        let before = unsafeBitCast(method_getImplementation(method), to: Build.self)
        let build: @convention(block) (UIWindow, any UIMenuBuilder) -> Void = { window, builder in
            before(window, name, builder)
            MainActor.assumeIsolated { extend(builder, in: window) }
        }
        class_replaceMethod(UIWindow.self, name, imp_implementationWithBlock(build), method_getTypeEncoding(method))
    }()

    private static func extend(_ builder: any UIMenuBuilder, in window: UIWindow) {
        guard builder.system == .context, let selected = selected(in: window), action(for: selected) != nil else { return }
        let item = UIAction(title: title) { [weak window] _ in
            // The handles may have moved since the menu was made.
            guard let window, let now = Self.selected(in: window), let run = action(for: now) else { return }
            now.view.resignFirstResponder()
            run()
        }
        builder.insertSibling(UIMenu(options: .displayInline, children: [item]), beforeMenu: .standardEdit)
    }

    /// The words selected in a text that can only be read. A field is not one: what is typed there is not added to a chat.
    static func selected(in window: UIWindow) -> Selected? {
        guard let view = window.firstResponder, !(view is UITextField), (view as? UITextView)?.isEditable != true,
              let input = view as? any UITextInput, let range = input.selectedTextRange, !range.isEmpty,
              let words = input.text(in: range), !SelectionText.trimmed(words).isEmpty,
              let whole = input.textRange(from: input.beginningOfDocument, to: input.endOfDocument), let all = input.text(in: whole)
        else { return nil }
        return Selected(words: words, all: all, view: view)
    }

    /// What the page around the selected text does with it, if anything.
    static func action(for selected: Selected) -> (() -> Void)? {
        let around = places.allObjects.filter { $0.window != nil && $0.window === selected.view.window }
            .first { $0.bounds.intersects(selected.view.convert(selected.view.bounds, to: $0)) }
        return around?.action(selected)
    }
}

private extension UIView {
    var firstResponder: UIView? {
        if isFirstResponder { return self }
        for view in subviews { if let found = view.firstResponder { return found } }
        return nil
    }
}

/// Put behind text that can be selected: says what "Add to chat" does with a selection there, or `nil` for no such item.
struct SelectionPlace: UIViewRepresentable {
    /// The marker lies behind the text, so its coordinates are the ones of that text.
    let action: @MainActor (SelectionMenu.Selected, _ marker: UIView) -> (() -> Void)?

    func makeUIView(context: Context) -> Marker {
        let marker = Marker()
        marker.isUserInteractionEnabled = false
        marker.isAccessibilityElement = false
        marker.perform = action
        SelectionMenu.add(marker)
        return marker
    }

    func updateUIView(_ marker: Marker, context: Context) { marker.perform = action }

    static func dismantleUIView(_ marker: Marker, coordinator: ()) { marker.perform = nil }

    final class Marker: UIView {
        var perform: (@MainActor (SelectionMenu.Selected, UIView) -> (() -> Void)?)?
        func action(_ selected: SelectionMenu.Selected) -> (() -> Void)? { perform?(selected, self) }
    }
}
