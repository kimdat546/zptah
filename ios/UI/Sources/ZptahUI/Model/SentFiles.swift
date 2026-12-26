import CryptoKit
import Foundation
import UIKit

/// A file of a sent message, as this phone knows it.
public struct SentFile: Identifiable, Hashable, Codable, Sendable {
    public var id: String
    public var name: String
    /// The size of a picture; `nil` for any other file, and for a picture the phone cannot read.
    public var width: Double?
    public var height: Double?
    public var isPicture: Bool { width != nil }

    init(_ file: ComposerAttachment) {
        id = file.id
        name = file.name
        if file.isImage, let size = PictureData.size(file.data) {
            width = size.width
            height = size.height
        }
    }
}

/// What the phone knows of the files of a message in the chat.
public enum KnownFiles: Hashable, Sendable {
    case files([SentFile])
    /// Likely these, and not certain yet: only their shapes are shown.
    case unsure([SentFile])
}

/// The pictures sent from this phone, made small, so that they can be seen on their messages at once, and from a computer
/// that says only how many files a message has. In the caches folder, at most `limit` bytes; signing out and forgetting
/// a computer remove them. The pictures a computer sent are kept beside them, under the same rules.
///
/// The computer does not say which message a send became. One is taken for it only when its words and number of files
/// are the same, it came after the send, and there are exactly as many such messages as sends. Once the chat has come
/// to rest it is remembered by its time on the computer, which does not change, unlike the ids of the rows.
@MainActor
public final class SentFiles {
    struct Send: Codable, Equatable {
        var id = UUID()
        var computer: String
        var chat: String
        /// A digest: the words themselves are not kept.
        var words: String
        var wordless: Bool
        var files: [SentFile]
        /// The last message the chat had, by the computer's clock.
        var after: Int64
        /// The chat was working, so the message had to wait, and another one could come first.
        var waited: Bool
        var at: Date
        /// The computer took it, or may have.
        var taken = false
        /// The time of the message it became, once that is certain.
        var message: Int64?
        var bytes = 0
    }

    public static let app = SentFiles(folder: FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?.appendingPathComponent("sent-pictures", isDirectory: true))
    /// The longer side of a kept picture.
    nonisolated static let side = 1200
    static let openFor: TimeInterval = 12 * 3600

    let folder: URL?
    let limit: Int
    let receivedLimit: Int
    private(set) var sends: [Send] = []
    private var isRead = false
    /// Goes up with each wipe: what was on its way then is not counted.
    private var wipes = 0
    /// Goes up when anything received was removed: a picture asked for before that is not kept.
    private(set) var forgotten = 0
    /// Pictures whose small copy is not written; all of them without a folder.
    private var fresh: [String: Data] = [:]
    /// Everything on disk happens here in order, so a wipe is never followed by a write that was on its way.
    private let queue = DispatchQueue(label: "app.zptah.sent-pictures", qos: .utility)

    /// `nil` keeps them in memory only (samples and tests).
    public init(folder: URL?, limit: Int = 40 * 1024 * 1024, receivedLimit: Int = 40 * 1024 * 1024) {
        self.folder = folder
        self.limit = limit
        self.receivedLimit = receivedLimit
    }

    // MARK: Sending

    static func words(_ text: String) -> String {
        SHA256.hash(data: Data(text.trimmingCharacters(in: .whitespacesAndNewlines).utf8)).map { String(format: "%02x", $0) }.joined()
    }

    nonisolated static func key(_ chat: ChatRef) -> String { (chat.kind == .mono ? "mono:" : "session:") + chat.id }

    /// A message with files is on its way. `nil` when it was known already: another try of the same message.
    func begin(_ text: String, _ files: [ComposerAttachment], computer: String, chat: ChatRef, after: Int64, waited: Bool, now: Date = Date()) -> UUID? {
        read()
        guard isRead else { return nil }
        let words = Self.words(text), key = Self.key(chat), ids = files.map(\.id)
        if sends.contains(where: { $0.computer == computer && $0.chat == key && $0.words == words && $0.files.map(\.id) == ids }) { return nil }
        let send = Send(computer: computer, chat: key, words: words, wordless: text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                        files: files.map(SentFile.init), after: after, waited: waited, at: now)
        sends.append(send)
        for file in send.files where file.isPicture { fresh[file.id] = files.first { $0.id == file.id }?.data }
        keep(send)
        return send.id
    }

    func taken(_ id: UUID) {
        guard let at = sends.firstIndex(where: { $0.id == id }) else { return }
        sends[at].taken = true
        save()
    }

    func drop(_ ids: Set<UUID>) { remove { ids.contains($0.id) } }

    /// The message was given up by the user.
    func drop(files: [ComposerAttachment]) {
        let ids = Set(files.map(\.id))
        remove { $0.message == nil && $0.files.contains { ids.contains($0.id) } }
    }

    // MARK: Finding the message

    struct Message {
        let id: String
        let text: String
        let files: Int
        let at: Int64
    }

    /// The files of the messages of a chat, by row.
    func match(_ messages: [Message], computer: String, chat: ChatRef, isWorking: Bool, now: Date = Date()) -> [String: KnownFiles] {
        read()
        let key = Self.key(chat)
        let mine = sends.filter { $0.computer == computer && $0.chat == key }
        guard !mine.isEmpty else { return [:] }
        var result: [String: KnownFiles] = [:]
        var claimed: Set<Int64> = []
        var words: [String: String] = [:]
        for message in messages { words[message.id] = Self.words(message.text) }
        for send in mine {
            guard let at = send.message else { continue }
            claimed.insert(at)
            if let message = messages.first(where: { $0.at == at && $0.files == send.files.count && words[$0.id] == send.words }) { result[message.id] = .files(send.files) }
        }
        var gone: Set<UUID> = [], settled = false
        struct Likeness: Hashable { let words: String; let files: Int }
        for (like, group) in Dictionary(grouping: mine.filter { $0.message == nil }, by: { Likeness(words: $0.words, files: $0.files.count) }) {
            let start = group.map(\.after).min() ?? 0
            let found = messages.filter { $0.at > start && !claimed.contains($0.at) && $0.files == like.files && words[$0.id] == like.words }.sorted { $0.at < $1.at }
            // More messages than sends, or one from before its send: some came from elsewhere, and nothing says which.
            guard found.count <= group.count, zip(found, group).allSatisfy({ $0.at > $1.after }) else {
                gone.formUnion(group.map(\.id))
                continue
            }
            // At rest nothing waits any more: every message that was taken is in the chat.
            let rests = !isWorking && found.count == group.count && group.allSatisfy(\.taken)
            for (message, send) in zip(found, group) {
                // Without words, one that came from elsewhere first looks the same until this one is there too.
                result[message.id] = send.wordless && send.waited && !rests ? .unsure(send.files) : .files(send.files)
                if rests, let at = sends.firstIndex(where: { $0.id == send.id }) {
                    sends[at].message = message.at
                    settled = true
                }
            }
            if found.isEmpty { gone.formUnion(group.filter { now.timeIntervalSince($0.at) > Self.openFor }.map(\.id)) }
        }
        if !gone.isEmpty { drop(gone) } else if settled { save() }
        return result
    }

    // MARK: The pictures

    private nonisolated static func name(_ file: String) -> String { SHA256.hash(data: Data(file.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined() + ".jpg" }

    /// A sent picture, as kept.
    func data(_ file: SentFile) async -> Data? {
        if let data = fresh[file.id] { return data }
        guard let url = folder?.appendingPathComponent(Self.name(file.id)) else { return nil }
        return await withCheckedContinuation { go in queue.async { go.resume(returning: try? Data(contentsOf: url)) } }
    }

    private func keep(_ send: Send) {
        guard let folder else { return }
        save()
        let pictures = send.files.filter(\.isPicture).compactMap { file in fresh[file.id].map { (file.id, $0) } }
        guard !pictures.isEmpty else { return }
        let turn = wipes
        queue.async { [weak self] in
            var bytes = 0
            var written: [String] = []
            for (id, data) in pictures {
                // Drawn anew: nothing but the picture is kept, not where it was taken.
                guard let small = PictureData.image(data, maxSide: Self.side), let jpeg = UIImage(cgImage: small).jpegData(compressionQuality: 0.8) else { continue }
                do {
                    try jpeg.write(to: folder.appendingPathComponent(Self.name(id)), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
                    bytes += jpeg.count
                    written.append(id)
                } catch {}
            }
            DispatchQueue.main.async { [bytes, written] in MainActor.assumeIsolated { if let self, self.wipes == turn { self.wrote(send.id, bytes, written) } } }
        }
    }

    private func wrote(_ id: UUID, _ bytes: Int, _ files: [String]) {
        for file in files { fresh[file] = nil }
        // Dropped meanwhile: what was written goes with the next save.
        if let at = sends.firstIndex(where: { $0.id == id }) { sends[at].bytes = bytes }
        var total = sends.reduce(0) { $0 + $1.bytes }
        while total > limit, sends.count > 1 { total -= sends.removeFirst().bytes }
        save()
    }

    // MARK: Pictures from the computer

    /// Holds a folder for each computer. File names are digests: neither names nor chats can be read from them.
    private nonisolated static let receivedFolder = "received"

    private nonisolated static func digest(_ text: String) -> String { SHA256.hash(data: Data(text.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined() }

    private func received(computer: String) -> URL? {
        folder?.appendingPathComponent(Self.receivedFolder, isDirectory: true).appendingPathComponent(Self.digest(computer), isDirectory: true)
    }

    func received(_ picture: String, _ side: Int, computer: String) async -> Data? {
        guard let url = received(computer: computer)?.appendingPathComponent(Self.digest("\(side)\n\(picture)") + ".jpg") else { return nil }
        return await withCheckedContinuation { go in
            queue.async {
                let data = try? Data(contentsOf: url)
                // The ones looked at last stay longest.
                if data != nil { try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path) }
                go.resume(returning: data)
            }
        }
    }

    /// `turn`: `forgotten` when it was asked for.
    func keepReceived(_ data: Data, _ picture: String, _ side: Int, computer: String, turn: Int) {
        guard turn == forgotten, let folder, let own = received(computer: computer) else { return }
        let all = folder.appendingPathComponent(Self.receivedFolder, isDirectory: true), limit = receivedLimit
        queue.async {
            try? FileManager.default.createDirectory(at: own, withIntermediateDirectories: true)
            try? data.write(to: own.appendingPathComponent(Self.digest("\(side)\n\(picture)") + ".jpg"), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            Self.trim(all, to: limit)
        }
    }

    /// The oldest go first.
    private nonisolated static func trim(_ folder: URL, to limit: Int) {
        let keys: Set<URLResourceKey> = [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey]
        var files: [(url: URL, bytes: Int, at: Date)] = []
        for case let url as URL in FileManager.default.enumerator(at: folder, includingPropertiesForKeys: Array(keys)) ?? .init() {
            guard let read = try? url.resourceValues(forKeys: keys), read.isRegularFile == true else { continue }
            files.append((url, read.fileSize ?? 0, read.contentModificationDate ?? .distantPast))
        }
        var total = files.reduce(0) { $0 + $1.bytes }
        for file in files.sorted(by: { $0.at < $1.at }) where total > limit {
            try? FileManager.default.removeItem(at: file.url)
            total -= file.bytes
        }
    }

    // MARK: The list on disk

    private nonisolated static let list = "list.json"

    /// Not read while the phone has not been unlocked since it started: then nothing is kept or written over.
    private func read() {
        guard !isRead else { return }
        guard let folder else { isRead = true; return }
        let url = folder.appendingPathComponent(Self.list)
        if FileManager.default.fileExists(atPath: url.path) {
            guard let data = try? Data(contentsOf: url) else { return }
            let there = Set((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
            // iOS may have emptied the caches in part.
            sends = ((try? JSONDecoder().decode([Send].self, from: data)) ?? []).filter { $0.files.allSatisfy { !$0.isPicture || there.contains(Self.name($0.id)) } }
        }
        isRead = true
    }

    /// Writes the list, and removes the pictures that are in it no more.
    private func save() {
        guard let folder, let data = try? JSONEncoder().encode(sends) else { return }
        let known = Set(sends.flatMap(\.files).map { Self.name($0.id) } + [Self.list, Self.receivedFolder])
        queue.async {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try? data.write(to: folder.appendingPathComponent(Self.list), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            for name in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] where !known.contains(name) {
                try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))
            }
        }
    }

    private func remove(_ which: (Send) -> Bool) {
        read()
        let left = sends.filter { !which($0) }
        guard left.count != sends.count else { return }
        let ids = Set(left.flatMap(\.files).map(\.id))
        sends = left
        fresh = fresh.filter { ids.contains($0.key) }
        save()
    }

    public func remove(computer: String) {
        remove { $0.computer == computer }
        forgotten += 1
        SentThumbnails.clear()
        let received = received(computer: computer)
        queue.sync { if let received { try? FileManager.default.removeItem(at: received) } }
    }

    /// Forgets the computers the account no longer has.
    public func keep(only computers: [String]) {
        remove { !computers.contains($0.computer) }
        guard let all = folder?.appendingPathComponent(Self.receivedFolder, isDirectory: true) else { return }
        let known = Set(computers.map(Self.digest))
        queue.async {
            for name in (try? FileManager.default.contentsOfDirectory(atPath: all.path)) ?? [] where !known.contains(name) {
                try? FileManager.default.removeItem(at: all.appendingPathComponent(name))
            }
        }
    }

    public func wipe() {
        wipes += 1
        forgotten += 1
        sends = []
        fresh = [:]
        isRead = true
        SentThumbnails.clear()
        guard let folder else { return }
        queue.sync { try? FileManager.default.removeItem(at: folder) }
    }

    /// For the tests: what was asked of the disk is done.
    func settle() async {
        await withCheckedContinuation { go in queue.async { DispatchQueue.main.async { go.resume() } } }
        await withCheckedContinuation { go in queue.async { go.resume() } }
    }
}

/// The sent files of one computer, for its chats.
@MainActor
public struct SentFilesOfComputer {
    let all: SentFiles
    let computer: String

    public init(_ all: SentFiles, computer: String) {
        self.all = all
        self.computer = computer
    }

    /// A message that is in the chat, or will be: the next one like it after `after`.
    public func remember(_ text: String, _ files: [ComposerAttachment], in chat: ChatRef, after: Date? = nil) {
        if let id = all.begin(text, files, computer: computer, chat: chat, after: after.map(ChatStore.milliseconds) ?? 0, waited: false) { all.taken(id) }
    }
}

/// A message with files that has left the box and is not in the chat yet.
public struct OutgoingFiles: Hashable, Sendable {
    public var text: String
    public var attachments: [ComposerAttachment]
    /// The computer has it. It shows it once it gets to it.
    public var taken = false
    var after: Int64?
    let id = UUID()

    public init(text: String, attachments: [ComposerAttachment], taken: Bool = false) {
        self.text = text
        self.attachments = attachments
        self.taken = taken
    }
}

extension ChatStore {
    /// How long a taken message is shown when the chat does not get it.
    static let takenFor = Duration.seconds(180)

    private var sentMessages: [SentFiles.Message] {
        items.compactMap { item in
            guard case .user(let text) = item.content, let own = item.own, own.files > 0, let at = own.at else { return nil }
            return .init(id: item.id, text: text, files: own.files, at: Self.milliseconds(at))
        }
    }

    nonisolated static func milliseconds(_ date: Date) -> Int64 { Int64((date.timeIntervalSince1970 * 1000).rounded()) }

    /// The time of the last message the chat shows; `nil` when what is in the chat is not known.
    var lastSentAt: Int64? {
        if let last = items.lazy.compactMap({ $0.own?.at }).max() { return Self.milliseconds(last) }
        return hasOlder || (items.isEmpty && !isNew) ? nil : 0
    }

    /// Follows the rows, at once, so that a message is drawn with its pictures the first time.
    func findSentFiles() {
        let messages = sentMessages
        // Without words of its own to go by, a message is this one when it came after it.
        if let out = outgoing, let after = out.after, messages.contains(where: { message in
            message.at > after && message.files == out.attachments.count && (out.taken || SentFiles.words(message.text) == SentFiles.words(out.text))
        }) { outgoing = nil }
        guard let sent else { return }
        let found = messages.isEmpty ? [:] : sent.all.match(messages, computer: sent.computer, chat: ref, isWorking: isWorking)
        if found != knownFiles { knownFiles = found }
    }

    /// The message leaves the box and is shown in the chat while it is sent.
    func showOutgoing(_ text: String, _ files: [ComposerAttachment], after: Int64?) -> UUID? {
        var out = OutgoingFiles(text: text, attachments: files)
        out.after = after
        outgoing = out
        guard let sent, let after else { return nil }
        return sent.all.begin(text, files, computer: sent.computer, chat: ref, after: after, waited: isWorking)
    }

    func outgoingTaken() {
        guard var out = outgoing else { return }
        out.taken = true
        outgoing = out
        findSentFiles()
        let writing = writing
        Task {
            try? await Task.sleep(for: Self.takenFor)
            // A stopped instance may take longer to start; `checkOutbox` follows that.
            while writing.waking != nil { try? await Task.sleep(for: .seconds(5)) }
            if writing.outgoing?.id == out.id { writing.outgoing = nil }
        }
    }
}
