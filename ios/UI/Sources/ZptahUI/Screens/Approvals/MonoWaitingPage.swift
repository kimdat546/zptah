import SwiftUI

/// A Mono the computer says needs you, with no request, card or question to answer here: it is out of usage, or what it
/// waits for is not sent to a phone. Never an empty page while the computer says so.
struct MonoWaitingPage: View {
    let store: AppStore
    @Bindable var chat: ChatStore
    @Environment(\.dismiss) private var dismiss

    static func applies(store: AppStore, chat: ChatStore) -> Bool {
        guard chat.ref.kind == .mono else { return false }
        if chat.usageLimit != nil { return true }
        // Until the chat is read it is not known what is in it.
        return summary(store: store, chat: chat.ref)?.wait != nil && (!chat.items.isEmpty || chat.isNew)
    }

    private static func summary(store: AppStore, chat: ChatRef) -> MonoSummary? {
        chat.isChief ? store.chief : store.mono(chat.id)
    }

    var body: some View {
        Page(title: chat.usageLimit == nil ? "Needs you" : "Out of usage", subtitle: chat.ref.title, content: {
            if let limit = chat.usageLimit {
                UsageLimitSection(store: store, chat: chat, limit: limit)
                if !limit.resumeAtReset {
                    Text("It does not resume by itself.").type(.meta, Tone.muted).padding(.top, 14)
                }
            } else {
                EmptyState(icon: .alert, iconColor: Tone.warning, title: "Nothing to answer here", message: message).padding(.top, 80)
            }
        }, footer: {
            ActionFooter {
                Button("Open the chat") { openChat() }.buttonStyle(PillButtonStyle(variant: .secondary, height: 50))
            }
        })
        .bottomSheet(item: $chat.sheet, height: ChatSheetView.height) { sheet in
            ChatSheetView(store: store, chat: chat, sheet: sheet) { chat.sheet = nil }
        }
    }

    private var message: String {
        let computer = store.computer.name
        return switch Self.summary(store: store, chat: chat.ref)?.wait {
        case .approval: "It waits for an approval that is not sent to this phone. Answer it on \(computer)."
        case .browser: "Its browser needs you on \(computer)."
        case .question: "Its question has not reached this phone. Open the chat, or answer on \(computer)."
        default: "\(computer) says it needs you, and this phone finds nothing it can answer. It may be an approval or a browser notice shown only there."
        }
    }

    private func openChat() {
        if store.path.contains(.chat(chat.ref)) { dismiss() } else { store.open(chat.ref) }
    }
}
