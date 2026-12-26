import SwiftUI

/// The one line above the message box: how many messages wait on the computer. It opens the list.
struct QueueRow: View {
    let chat: ChatStore
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: 10) {
                Icon(.queue, size: 18).foregroundStyle(Tone.muted)
                Text(words).type(.labelRegular).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                Icon(.chevronUp, size: 16).foregroundStyle(Tone.muted)
            }
            .padding(.horizontal, 16)
            .frame(minHeight: Metric.touch)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .glass(Capsule(), elevation: .bar)
        .padding(.horizontal, Metric.margin)
        // It stands over the chat: the very largest sizes would leave none of it.
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .accessibilityLabel(words)
        .accessibilityHint("Shows the waiting messages")
        .accessibilityIdentifier("waiting-messages")
    }

    private var words: String {
        let count = chat.messageQueue?.messages.count ?? 0
        let failed = chat.messageQueue?.messages.filter(\.failed).count ?? 0
        var parts = count > 0 ? [count == 1 ? "1 message waiting" : "\(count) messages waiting"] : []
        if chat.messageQueue?.paused == true, count > 0 { parts.append("Paused") }
        if failed > 0 { parts.append("\(failed) not sent") }
        if chat.queueEdit != nil { parts.append(count > 0 ? "Edit not saved" : "An edit is not saved") }
        return parts.joined(separator: " · ")
    }
}

/// The waiting messages, and the editor of one of them.
struct QueueSheet: View {
    let store: AppStore
    let chat: ChatStore
    let close: () -> Void

    var body: some View {
        if chat.queueEdit != nil {
            QueueEditor(store: store, chat: chat, close: close)
        } else {
            list
        }
    }

    private var readOnly: Bool { !store.computer.canControl }
    private var online: Bool { store.computer.status == .online }

    private var list: some View {
        SheetScaffold(title: "Waiting messages", onDone: close) {
            VStack(alignment: .leading, spacing: 12) {
                if let note { Text(note).type(.meta, Tone.muted).padding(.horizontal, 4) }
                if let queue = chat.messageQueue, !queue.isEmpty {
                    ForEach(queue.messages) { card($0) }
                } else {
                    Text("Nothing is waiting.").type(.body, Tone.soft).padding(.horizontal, 4)
                }
            }
        }
    }

    private var note: String? {
        var parts: [String] = []
        if chat.messageQueue?.paused == true { parts.append("The queue is paused on \(store.computer.name).") }
        if !online {
            parts.append("\(store.computer.name) is not reachable now.")
        } else if readOnly {
            parts.append("This phone can only read. Give it Control on \(store.computer.name) to change these.")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    private func card(_ message: MessageQueue.Message) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            VStack(alignment: .leading, spacing: 4) {
                if !message.text.isEmpty { Text(message.text).type(.body).lineLimit(6) }
                ForEach(Array(message.files.enumerated()), id: \.offset) { _, file in
                    HStack(spacing: 6) {
                        Icon(file.isPicture ? .image : .file, size: 16).foregroundStyle(Tone.muted)
                        Text(file.name).type(.meta, Tone.soft).lineLimit(1).truncationMode(.middle)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(file.isPicture ? "Picture" : "File") \(file.name)")
                }
                if let state = message.state { Text(state).type(.meta, message.failed ? Tone.danger : Tone.muted) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            if !readOnly, message.canEdit || message.canRemove || message.canSend {
                FlowRow {
                    if message.canSend {
                        action(message.failed ? "Retry" : "Send now", .arrowUp, message) { store.changeQueued(message, .send, in: chat) }
                    }
                    if message.canEdit {
                        action("Edit", .edit, message) {
                            chat.queueEdit = QueueEdit(messageId: message.id, version: message.version, original: message.text, text: message.text)
                        }
                    }
                    if message.canRemove {
                        action(message.failed ? "Discard" : "Delete", .trash, message) { store.changeQueued(message, .remove, in: chat) }
                    }
                }
                .disabled(!online)
                .padding(.top, 4)
            } else {
                Color.clear.frame(height: 6)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .padding(.bottom, 6)
        .background(Tone.surface, in: RoundedRectangle(cornerRadius: Metric.cardRadius, style: .continuous))
        .pending(chat.key("queue/\(message.id)"))
    }

    private func action(_ title: String, _ icon: IconName, _ message: MessageQueue.Message, run: @escaping () -> Void) -> some View {
        Button(action: run) {
            QueueActionLabel(title: title, icon: icon)
        }
        .buttonStyle(PressableStyle())
        .accessibilityLabel("\(title), \(message.text.isEmpty ? message.files.first?.name ?? "message" : String(message.text.prefix(60)))")
        .accessibilityIdentifier("queue-\(title)-\(message.id)")
    }
}

private struct QueueActionLabel: View {
    let title: String
    let icon: IconName
    @Environment(\.isPending) private var isPending

    var body: some View {
        HStack(spacing: 6) {
            if isPending { Spinner(size: 16).foregroundStyle(Tone.accent) } else { Icon(icon, size: 16) }
            Text(title).type(.metaMedium).lineLimit(1).fixedSize()
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 36)
        .background(Tone.raised, in: Capsule())
        .touchTarget(height: 36)
    }
}

/// Writes over one waiting message. What is typed is kept until the computer has it or the user drops it.
private struct QueueEditor: View {
    let store: AppStore
    let chat: ChatStore
    let close: () -> Void
    @FocusState private var typing: Bool

    private var edit: QueueEdit { chat.queueEdit ?? QueueEdit(messageId: "", version: "", original: "", text: "") }
    /// The same message as it is now, never another one.
    private var current: MessageQueue.Message? { chat.messageQueue?.messages.first { $0.id == edit.messageId } }
    private var changedThere: Bool { current.map { $0.version != edit.version } ?? false }
    private var key: String { chat.key("queue/\(edit.messageId)") }
    /// While a save runs, the list may show its result before the answer is here.
    private var saving: Bool { store.changes.isRunning(key) }

    /// Why it cannot be saved over that message.
    private var blocked: String? {
        guard let current else { return "This message is no longer waiting on \(store.computer.name). Your text is kept." }
        if !store.computer.canControl { return "This phone can only read. Your text is kept." }
        if store.computer.status != .online { return "\(store.computer.name) is not reachable now. Your text is kept." }
        return current.canEdit && !current.sending ? nil : "\(store.computer.name) does not let this message change now. Your text is kept."
    }

    var body: some View {
        SheetScaffold(
            title: "Edit message", done: changedThere && !saving ? "Replace" : "Save", canDone: blocked == nil && !(edit.text.isEmpty && current?.files.isEmpty == true),
            cancel: ("Cancel", { chat.queueEdit = nil }), onDone: save
        ) {
            VStack(alignment: .leading, spacing: 12) {
                TextField("", text: Binding(get: { edit.text }, set: { chat.queueEdit?.text = $0 }), prompt: Text("Message").foregroundStyle(Tone.muted), axis: .vertical)
                    .type(.body)
                    .lineLimit(3...10)
                    .focused($typing)
                    .padding(14)
                    .background(Tone.surface, in: RoundedRectangle(cornerRadius: Metric.wellRadius, style: .continuous))
                    .accessibilityLabel("Waiting message")
                if saving {
                    EmptyView()
                } else if let blocked {
                    Banner(icon: .warning, title: "Not saved", subtitle: blocked, style: .warning)
                    if store.computer.canControl || current == nil {
                        Button {
                            chat.put(edit.text)
                            chat.queueEdit = nil
                            chat.wantsKeyboard = true
                            close()
                        } label: { Text("Move to message box") }
                            .buttonStyle(PillButtonStyle(variant: .secondary))
                    }
                } else if changedThere, let current {
                    Banner(icon: .warning, title: "It changed on \(store.computer.name)", subtitle: "Your text is not saved. Replace puts it over what it says now.", style: .warning)
                    Text("Now on \(store.computer.name)").type(.metaMedium, Tone.muted).padding(.horizontal, 4)
                    Text(current.text).type(.body, Tone.soft).padding(.horizontal, 4).textSelection(.enabled)
                }
            }
            .pending(key)
        }
        .onAppear { typing = true }
        .onChange(of: changedThere) { _, changed in
            guard changed, !saving else { return }
            // The keyboard would hide what it says now.
            typing = false
            AccessibilityNotification.Announcement("It changed on \(store.computer.name). Your text is not saved.").post()
        }
        // The answer of a save may come after the new list did.
        .onChange(of: saving) { if !saving, changedThere { typing = false } }
    }

    private func save() {
        guard let message = current, blocked == nil else { return }
        // The version of the words on screen: after a change there, that is the newest one, which was shown.
        store.changeQueued(message, .edit(edit.text), in: chat)
    }
}
