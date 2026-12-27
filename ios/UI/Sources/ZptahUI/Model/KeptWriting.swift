import Foundation
import ZptahGroup

/// What was typed and not sent, and the page that was open, on this phone's disk: iOS ends an app in the background
/// without a word. One file for each computer.
///
/// Only the words of a message box and of an unsaved edit of a waiting message are kept, and which tab and chat were open. Files, answers to questions, forms, and
/// everything of the vault are never written.
public struct WritingDisk {
    struct Kept: Codable, Equatable {
        var chats: [Chat] = []
        var place: AppStore.Place?
        var isEmpty: Bool { chats.isEmpty && place == nil }
    }

    struct Chat: Codable, Equatable {
        var isMono: Bool
        var id: String
        var draft = ""
        var replyTo: String?
        var unsent: Unsent?
        /// Words written over a waiting message and not saved.
        var edit: QueueEdit?
        var hiddenMove: HiddenMove?
        var isEmpty: Bool { draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && unsent == nil && edit == nil && hiddenMove == nil }
    }

    struct Unsent: Codable, Equatable {
        var text: String
        /// The computer may have it although it did not say so.
        var mayHaveArrived: Bool
        var before: [String]?
        var hadFiles: Bool
        /// Of a message that asked for a wake: the computer names it if it drops it.
        var commandId: String?
    }

    private let folder: SharedFolder

    public init(folder: URL) { self.folder = SharedFolder(url: folder) }

    /// In the app's own folder, not in the one it shares with its extensions.
    public static var app: WritingDisk? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first.map { WritingDisk(folder: $0.appendingPathComponent("unsent", isDirectory: true)) }
    }

    private func name(_ computer: String) -> String { Data(computer.utf8).map { String(format: "%02x", $0) }.joined() + ".json" }
    private func file(_ computer: String) -> URL { folder.url.appendingPathComponent(name(computer)) }

    /// `nil` when there is a file that cannot be read now: the phone was not unlocked since it started.
    func read(_ computer: String) -> Kept? {
        guard FileManager.default.fileExists(atPath: file(computer).path) else { return Kept() }
        guard let data = try? Data(contentsOf: file(computer)) else { return nil }
        return (try? JSONDecoder().decode(Kept.self, from: data)) ?? Kept()
    }

    /// Protected until the first unlock, and in no backup.
    func write(_ kept: Kept, for computer: String) {
        if kept.isEmpty { remove(computer) } else { try? folder.write(kept, to: name(computer)) }
    }

    public func remove(_ computer: String) { try? FileManager.default.removeItem(at: file(computer)) }

    /// Forgets the computers the account no longer has.
    public func keep(only computers: [String]) {
        let known = Set(computers.map(name))
        for file in (try? FileManager.default.contentsOfDirectory(at: folder.url, includingPropertiesForKeys: nil)) ?? [] where !known.contains(file.lastPathComponent) {
            try? FileManager.default.removeItem(at: file)
        }
    }

    public func wipe() { folder.wipe() }
}

extension AppStore {
    /// Where the app was: a tab, and the chat on top of it. Other pages are not opened again by themselves.
    public struct Place: Codable, Hashable, Sendable {
        var tab: String
        var chat: Chat?
        struct Chat: Codable, Hashable, Sendable {
            var isMono: Bool
            var id: String
            var title: String
        }
    }

    var place: Place {
        let chat = path.reversed().lazy.compactMap { route -> Place.Chat? in
            if case .chat(let ref) = route { Place.Chat(isMono: ref.kind == .mono, id: ref.id, title: self.title(of: ref)) } else { nil }
        }.first
        return Place(tab: tab.rawValue, chat: chat)
    }

    func notePlace() { shelf.note(place) }

    /// Goes back to `place`, unless the user or a notification went somewhere first.
    public func goBack(to place: Place) {
        guard path.isEmpty, tab == .home else { return }
        if let tab = Tab(rawValue: place.tab) { self.tab = tab }
        if let chat = place.chat { path = [.chat(ChatRef(chat.isMono ? .mono : .session, id: chat.id, title: chat.title))] }
    }
}

extension Writing {
    func kept(_ chat: ChatRef) -> WritingDisk.Chat {
        var kept = WritingDisk.Chat(isMono: chat.kind == .mono, id: chat.id, draft: draft, replyTo: replyTo, edit: queueEdit)
        // The computer forgets an ending after half an hour; a day later the phone does too.
        if let hiddenMove, hiddenMove.endedAt.map({ Date().timeIntervalSince1970 * 1000 - Double($0) < 86_400_000 }) != false { kept.hiddenMove = hiddenMove }
        if let unsent, !unsent.text.isEmpty {
            kept.unsent = .init(text: unsent.text, mayHaveArrived: unsent.mayHaveArrived, before: unsent.before.map { $0.sorted() }, hadFiles: !unsent.attachments.isEmpty, commandId: unsent.commandId)
        } else if let waking, !waking.text.isEmpty {
            // The computer has it, and drops it when the start fails.
            kept.unsent = .init(text: waking.text, mayHaveArrived: true, before: waking.before.map { $0.sorted() }, hadFiles: !waking.attachments.isEmpty, commandId: waking.commandId)
        } else if let outgoing, !outgoing.taken, !outgoing.text.isEmpty {
            kept.unsent = .init(text: outgoing.text, mayHaveArrived: true, before: nil, hadFiles: true)
        }
        return kept
    }

    func restore(_ kept: WritingDisk.Chat) {
        draft = kept.draft
        replyTo = kept.replyTo
        queueEdit = kept.edit
        hiddenMove = kept.hiddenMove
        guard let old = kept.unsent else { return }
        let files = old.hadFiles ? " Add its files again." : ""
        // What made a second try safe is gone with the app, so the words must not promise it.
        var message = UnsentMessage(text: old.text, problems: [
            old.mayHaveArrived
                ? SendProblem(cause: .other, title: "This message may have arrived", message: "Look in the chat before you send it again.\(files)")
                : SendProblem(cause: .other, title: "This message was not sent", message: "It was kept on this phone.\(files)"),
        ])
        message.doubt = old.mayHaveArrived
        message.kept = true
        message.before = old.before.map(Set.init)
        message.commandId = old.commandId
        unsent = message
    }
}
