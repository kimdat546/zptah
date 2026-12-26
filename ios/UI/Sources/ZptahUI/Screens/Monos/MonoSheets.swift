import SwiftUI

/// The sheets of part 3.6: actions on a Mono (S165), reset (S52), delete, Full access (S51) and a task (S47).
public enum MonoSheet: Hashable, Identifiable, Sendable {
    case actions(MonoSummary)
    case reset(MonoSummary)
    case delete(MonoSummary)
    case fullAccess(MonoSummary)
    case task(mono: String, id: String)

    public var id: Self { self }

    var height: CGFloat {
        switch self {
        case .actions: 520
        case .reset: 500
        case .delete: 560
        case .fullAccess: 520
        case .task: 566
        }
    }
}

struct MonoSheetView: View {
    let store: AppStore
    let sheet: MonoSheet

    var body: some View {
        switch sheet {
        case .actions(let mono): MonoActionsSheet(store: store, mono: mono)
        case .reset(let mono): ResetMonoSheet(store: store, mono: mono)
        case .delete(let mono): DeleteMonoSheet(store: store, mono: mono)
        case .fullAccess(let mono): FullAccessSheet(store: store, mono: mono)
        case .task(let mono, let id): MonoTaskSheet(store: store, mono: mono, id: id)
        }
    }
}

private struct MonoActionsSheet: View {
    let store: AppStore
    let mono: MonoSummary

    var body: some View {
        let unread = if case .unread = mono.activity { true } else { false }
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    PixelMono(mono.look, size: 40)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(mono.name).type(.headline).lineLimit(1).accessibilityAddTraits(.isHeader)
                        Text(mono.line).type(.meta, Tone.muted).lineLimit(1)
                    }
                }
                .padding(.horizontal, 4)
                .padding(.top, 16)
                Card {
                    button(unread ? "Mark as read" : "Mark as unread", unread ? .success : .circle) {
                        if unread { store.markRead(mono.chat) } else { store.markUnread(mono.chat) }
                        store.monoSheet = nil
                    }
                    RowDivider()
                    button("View details", .info) {
                        store.monoSheet = nil
                        store.path.append(.monos(.details(mono: mono.id)))
                    }
                    RowDivider()
                    button("Hide", .eyeOff, "Only on this phone") {
                        store.setHidden(true, mono: mono.id)
                        store.monoSheet = nil
                    }
                }
                MonoEndings(store: store, mono: mono)
                if store.monosBackend?.offersDelete != true { FootNote("Delete a Mono on the computer.") }
            }
            .padding(.horizontal, Metric.margin)
            .padding(.bottom, 8)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    private func button(_ title: String, _ icon: IconName, _ subtitle: String? = nil, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { ListRow(icon: icon, title: title, subtitle: subtitle, trailing: .none) }.buttonStyle(RowButtonStyle())
    }
}

/// Resetting and deleting, as far as the computer takes them from this phone.
struct MonoEndings: View {
    let store: AppStore
    let mono: MonoSummary

    var body: some View {
        let reset = store.monosBackend?.offersReset == true, delete = store.monosBackend?.offersDelete == true
        if reset || delete, store.canAnswerNow {
            Card {
                if reset { row("Reset conversation", .undo) { store.monoSheet = .reset(mono) } }
                if reset, delete { RowDivider() }
                if delete { row("Delete Mono", .trash) { store.monoSheet = .delete(mono) } }
            }
        }
    }

    private func row(_ title: String, _ icon: IconName, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { ListRow(icon: icon, title: title, iconColor: Tone.danger, titleColor: Tone.danger, trailing: .none) }.buttonStyle(RowButtonStyle())
    }
}

/// Deleting takes a passkey: when it cannot be asked for from here the sheet says where to do it.
private struct DeleteMonoSheet: View {
    let store: AppStore
    let mono: MonoSummary

    var body: some View {
        let computer = store.computer.name
        let elsewhere = store.monosBackend.map(\.deleteElsewhere) ?? "Delete it on \(computer)."
        ConfirmSheet(
            icon: .trash, color: Tone.danger, fill: Tone.dangerFill, title: "Delete \(mono.name)?",
            message: "\(mono.name) is removed from \(computer) and any work it is doing stops. This can't be undone from this phone.",
            messageAlignment: .leading
        ) {
            VStack(alignment: .leading, spacing: 8) {
                Text("**Removed:** its settings, browser data and action log.")
                Text("**Kept on \(computer):** its saved conversation, sessions and notes, and its folder with the soul, memory and habits.")
            }
            .type(.labelRegular, Tone.muted).frame(maxWidth: .infinity, alignment: .leading).padding(.top, 10)
            if let elsewhere {
                Text(elsewhere).type(.meta, Tone.warning)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 12)
            }
        } buttons: {
            if elsewhere == nil {
                Button { store.delete(mono) } label: { Label { Text("Delete Mono") } icon: { Icon(.fingerprint, size: 18) } }
                    .buttonStyle(PillButtonStyle(variant: .destructive, height: 50))
                    .disabled(!store.canAnswerNow)
            }
            Button(elsewhere == nil ? "Cancel" : "Close") { store.monoSheet = nil }.buttonStyle(PillButtonStyle(variant: .secondary, height: 50))
        }
    }
}

extension AppStore {
    /// Deletes a Mono after a passkey check. It leaves the screen once the computer no longer has it.
    @discardableResult
    func delete(_ mono: MonoSummary) -> Task<Void, Never>? {
        let id = mono.id
        monoSheet = nil
        return monoChange("mono/\(id)/delete", doing: "Deleting \(mono.name)", done: "\(mono.name) was deleted", failed: "\(mono.name) was not deleted",
                          check: { try await $0.isGone(mono: id) }, applied: { [weak self] in self?.forget(mono: id) }) { try await $0.delete(mono: id) }
    }

    /// Takes a Mono that is gone off the screen, with every page opened from it.
    func forget(mono id: String) {
        monos.removeAll { $0.id == id }
        let first = path.firstIndex { route in
            switch route {
            case .chat(let chat): chat.kind == .mono && chat.id == id
            case .monos(let page): page.mono == id
            default: false
            }
        }
        if let first { path.removeSubrange(first...) }
    }
}

/// S52. Resetting takes a passkey: when it cannot be asked for from here the sheet says where to do it.
private struct ResetMonoSheet: View {
    let store: AppStore
    let mono: MonoSummary
    @State private var files = false
    @State private var filesLabel: String?
    @State private var read = false

    var body: some View {
        let elsewhere = store.monosBackend.map(\.resetElsewhere) ?? "Reset it on \(store.computer.name)."
        let passkey = elsewhere == nil
        ConfirmSheet(
            icon: .trash, color: Tone.danger, fill: Tone.dangerFill, title: "Reset \(mono.name)'s conversation?",
            message: "All messages in this chat are deleted and any reply in progress stops. This can't be undone. Its soul, memory and habits are kept.",
            messageAlignment: .leading
        ) {
            if passkey, filesLabel != nil {
                Card { SwitchRow(icon: .file, title: "Also delete the \(filesLabel ?? "") session files", subtitle: "On \(store.computer.name). They can't be recovered.", isOn: $files) }.padding(.top, 14)
            }
            if let elsewhere {
                Text(elsewhere).type(.meta, Tone.warning)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 12)
            }
        } buttons: {
            if passkey {
                Button {
                    let id = mono.id, files = files && filesLabel != nil
                    store.monoChange("mono/\(id)/reset", doing: "Resetting the conversation", done: "Conversation reset", failed: "The conversation was not reset", check: { try await $0.wasReset(mono: id) }) { backend in try await backend.reset(mono: id, deleteFiles: files) }
                    store.monoSheet = nil
                } label: { Label { Text("Reset conversation") } icon: { Icon(.fingerprint, size: 18) } }
                .buttonStyle(PillButtonStyle(variant: .destructive, height: 50))
                // Not before it is known whether there is a choice about the session files.
                .disabled(!store.canAnswerNow || !read)
            }
            Button(passkey ? "Cancel" : "Close") { store.monoSheet = nil }.buttonStyle(PillButtonStyle(variant: .secondary, height: 50))
        }
        .task {
            filesLabel = try? await store.monosBackend?.details(of: mono.id).resetFilesLabel
            read = true
        }
    }
}

private struct FullAccessSheet: View {
    let store: AppStore
    let mono: MonoSummary

    var body: some View {
        FullAccessConfirm(store: store, name: mono.name) {
            let id = mono.id
            let chat = ChatStore(mono.chat)
            store.monoChange(chat.key("access"), doing: "Turning on Full access", done: "Full access is on", failed: "Full access was not turned on", check: { [store] _ in
                guard let composer = store.composer else { throw BackendError(store.cannotChange) }
                try await composer.loadCatalog(chat)
                return chat.catalog?.access == "full-access"
            }) { backend in try await backend.turnOnFullAccess(mono: id) }
            store.monoSheet = nil
        } close: {
            store.monoSheet = nil
        }
    }
}

/// S51. Full access takes a passkey: when it cannot be asked for from here the sheet says where to do it.
struct FullAccessConfirm: View {
    let store: AppStore
    let name: String
    var title = "Turn on Full access"
    let confirm: () -> Void
    let close: () -> Void

    var body: some View {
        let elsewhere = store.monosBackend.map(\.fullAccessElsewhere) ?? "Turn it on at \(store.computer.name)."
        ConfirmSheet(
            icon: .warning, color: Tone.warning, fill: Tone.warningFill, title: "Turn on Full access?",
            message: "\(name) and the sessions it runs will act without asking first: any command, any file change, and the network.",
            messageAlignment: .leading
        ) {
            Text("Something harmful in a page it reads could make it do damage. Turn this on only for a Mono you trust. Payments still ask.")
                .type(.labelRegular, Tone.muted).frame(maxWidth: .infinity, alignment: .leading).padding(.top, 10)
            if let elsewhere {
                Text(elsewhere).type(.meta, Tone.warning)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 12)
            }
        } buttons: {
            if elsewhere == nil {
                Button(action: confirm) { Label { Text(title) } icon: { Icon(.fingerprint, size: 18) } }
                    .buttonStyle(PillButtonStyle(variant: .warning, height: 50))
                    .disabled(!store.canAnswerNow)
            }
            Button(elsewhere == nil ? "Cancel" : "Close", action: close).buttonStyle(PillButtonStyle(variant: .secondary, height: 50))
        }
    }
}
