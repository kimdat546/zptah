import SwiftUI

/// What the + of a message box offers.
enum AddChoice: CaseIterable, Identifiable {
    case photos, camera, files, commands

    var id: Self { self }

    var title: String {
        switch self {
        case .photos: "Photo library"
        case .camera: "Take a photo"
        case .files: "Choose a file"
        case .commands: "Skills and commands"
        }
    }

    var icon: IconName {
        switch self {
        case .photos: .image
        case .camera: .camera
        case .files: .file
        case .commands: .code
        }
    }
}

extension View {
    /// The choices of the +, on a sheet of the design. The system's action sheet is see-through, and its words could not
    /// be read over a long message. `choose` runs once the sheet has gone, so that it can present the next thing.
    func addSheet(isPresented: Binding<Bool>, choices: [AddChoice], choose: @escaping (AddChoice) -> Void) -> some View {
        modifier(AddSheet(isPresented: isPresented, choices: choices, choose: choose))
    }
}

private struct AddSheet: ViewModifier {
    @Binding var isPresented: Bool
    let choices: [AddChoice]
    let choose: (AddChoice) -> Void
    @State private var chosen: AddChoice?

    func body(content: Content) -> some View {
        content.bottomSheet(isPresented: $isPresented, height: 140 + 56 * CGFloat(choices.count), onDismiss: {
            guard let choice = chosen else { return }
            chosen = nil
            choose(choice)
        }) {
            SheetScaffold(title: "Add", done: nil, cancel: ("Cancel", { isPresented = false }), onDone: {}) {
                RowGroup(choices) { choice in
                    Button {
                        chosen = choice
                        isPresented = false
                    } label: { ListRow(icon: choice.icon, title: choice.title, trailing: .none) }
                        .buttonStyle(RowButtonStyle())
                }
            }
        }
    }
}
