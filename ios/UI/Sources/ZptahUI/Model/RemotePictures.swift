import CryptoKit
import Foundation
import UIKit

/// The files of a message as the computer lists them. A picture is asked for by its place in `files`.
public struct ListedFiles: Hashable, Sendable {
    public struct File: Hashable, Sendable {
        public var name: String
        /// The computer can send a picture of it.
        public var isPicture: Bool

        public init(name: String, isPicture: Bool) {
            self.name = name
            self.isPicture = isPicture
        }
    }

    /// Positions, not names: the computer counts its rows anew when it loads older ones, and "p42t7" is a turn of an
    /// earlier page.
    public var turnId: String
    public var itemId: String
    public var files: [File]

    public init(turnId: String, itemId: String, files: [File]) {
        self.turnId = turnId
        self.itemId = itemId
        self.files = files
    }
}

/// One picture of a message in a chat, as `conversation.attachment` asks for it.
public struct PictureAsk: Hashable, Sendable {
    public let chat: ChatRef
    public let turnId: String
    public let itemId: String
    public let index: Int
    /// As listed: an answer with another name is of another file.
    public let name: String
    /// When the message was sent, by the computer's clock.
    public let at: Date?

    public init(chat: ChatRef, turnId: String, itemId: String, index: Int, name: String, at: Date?) {
        self.chat = chat
        self.turnId = turnId
        self.itemId = itemId
        self.index = index
        self.name = name
        self.at = at
    }

    /// The question itself, for as long as the rows keep their ids.
    var place: String { [SentFiles.key(chat), turnId, itemId, String(index), name].joined(separator: "\n") }
    /// The picture, whatever the ids are by then: by the time of its message, which does not change. `nil` without one.
    var lasting: String? { at.map { [SentFiles.key(chat), "at", String(ChatStore.milliseconds($0)), String(index), name].joined(separator: "\n") } }
}

/// Why a picture did not come.
public enum PictureFailure: Error, Hashable, Sendable {
    /// `not_found`: gone from the computer, or changed since it was sent.
    case notFound
    /// `unsupported_target`, or an answer that is not a picture.
    case unreadable
    case tooLarge, notSelected, revoked, busy
    /// The answer was of another file: the rows of the chat had moved.
    case moved
    case noAnswer, offline
    /// Anything else the computer says, in its words.
    case other(String)

    public static func from(code: String?, message: String) -> PictureFailure {
        switch code {
        case "not_found": .notFound
        case "unsupported_target": .unreadable
        case "too_large": .tooLarge
        case "not_selected": .notSelected
        case "revoked": .revoked
        case "busy", "rate_limited": .busy
        case "timeout": .noAnswer
        default: .other(message)
        }
    }

    /// The same question gets the same answer, so a row that comes back on screen does not ask again.
    var isFinal: Bool {
        switch self {
        case .notFound, .unreadable, .tooLarge, .notSelected, .moved: true
        case .revoked, .busy, .noAnswer, .offline, .other: false
        }
    }

    var canRetry: Bool { self != .unreadable && self != .tooLarge }

    func text(_ computer: String) -> String {
        switch self {
        case .notFound: "It is no longer on \(computer), or it changed after it was sent."
        case .unreadable: "\(computer) could not make a picture of it."
        case .tooLarge: "It is too large to send. Open this chat on \(computer) to see it."
        case .notSelected: "\(computer) does not share this chat with this phone."
        case .revoked: "\(computer) took this phone's access away."
        case .busy: "\(computer) is busy. Try again in a moment."
        case .moved: "The chat changed meanwhile. Try again."
        case .noAnswer: "\(computer) did not answer."
        case .offline: "\(computer) cannot be reached now."
        case .other(let message):
            message.isEmpty ? "\(computer) did not send it." : HiddenText.name(String(message.prefix(200)))
        }
    }
}

/// Asks the computer for the pictures of messages: a few at a time, only while somebody waits for them, and each once.
///
/// The computer cannot be told to stop, so a call that was made keeps its place until it ends. When nobody waits any
/// more its answer is dropped and not kept: by then the ids it was asked with may be those of another message.
@MainActor
public final class RemotePictures {
    typealias Fetch = @MainActor (PictureAsk, Int) async throws -> Data

    /// Thumbnails asked for at once. The one opened full screen does not wait for them.
    static let atOnce = 2
    /// The longest side the computer sends.
    static let largest = 1600
    /// How long a thumbnail waits after each "busy".
    var pauses: [Duration] = [.seconds(2), .seconds(5)]

    private struct Place: Hashable { let picture: String; let side: Int }
    private final class Load {
        let ask: PictureAsk
        let opened: Bool
        var waiting: [UUID: CheckedContinuation<Data, Error>] = [:]
        init(_ ask: PictureAsk, opened: Bool) { self.ask = ask; self.opened = opened }
    }

    private let kept: SentFilesOfComputer?
    private let fetch: Fetch
    private var loads: [Place: Load] = [:]
    /// Not asked yet, in order.
    private var queue: [Place] = []
    private var running = 0
    private var refused: [String: PictureFailure] = [:]

    init(kept: SentFilesOfComputer?, fetch: @escaping Fetch) {
        self.kept = kept
        self.fetch = fetch
    }

    // MARK: What the screens use

    private func memory(_ ask: PictureAsk) -> String { (kept?.computer ?? "") + "\n" + (ask.lasting ?? ask.place) }

    /// One that was drawn already.
    func drawn(_ ask: PictureAsk, side: Int) -> CGImage? { SentThumbnails.image(memory(ask), side) }

    /// Throws `PictureFailure`, or `CancellationError` when the row went away.
    func thumbnail(_ ask: PictureAsk, side: Int) async throws -> CGImage {
        if let image = drawn(ask, side: side) { return image }
        let turn = kept?.all.forgotten
        var pauses = pauses[...]
        while true {
            do {
                let bytes = try await data(ask, side: side)
                guard let image = await PictureData.decode(bytes, maxSide: side) else { throw PictureFailure.unreadable }
                try Task.checkCancellation()
                // Signed out meanwhile: nothing comes back into memory.
                if turn == kept?.all.forgotten { SentThumbnails.keep(image, memory(ask), side) }
                return image
            } catch PictureFailure.busy {
                guard let pause = pauses.popFirst() else { throw PictureFailure.busy }
                try await Task.sleep(for: pause)
            }
        }
    }

    /// For the full screen. Asks again whatever the answer was before.
    func large(_ ask: PictureAsk) async throws -> Data {
        refused[ask.place] = nil
        return try await data(ask, side: Self.largest, opened: true)
    }

    // MARK: Asking

    private func data(_ ask: PictureAsk, side: Int, opened: Bool = false) async throws -> Data {
        if let lasting = ask.lasting, let kept, let data = await kept.all.received(lasting, side, computer: kept.computer) { return data }
        try Task.checkCancellation()
        if let failure = refused[ask.place] { throw failure }
        let place = Place(picture: ask.place, side: side), id = UUID()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { go in
                if let load = loads[place] {
                    load.waiting[id] = go
                } else {
                    let load = Load(ask, opened: opened)
                    load.waiting[id] = go
                    loads[place] = load
                    if opened { queue.insert(place, at: 0) } else { queue.append(place) }
                }
                start()
            }
        } onCancel: {
            Task { @MainActor in self.leave(place, id) }
        }
    }

    private func leave(_ place: Place, _ id: UUID) {
        guard let load = loads[place], let go = load.waiting.removeValue(forKey: id) else { return }
        go.resume(throwing: CancellationError())
        if load.waiting.isEmpty, let at = queue.firstIndex(of: place) {
            queue.remove(at: at)
            loads[place] = nil
        }
    }

    private func start() {
        while let at = queue.firstIndex(where: { running < Self.atOnce || running == Self.atOnce && loads[$0]?.opened == true }) {
            let place = queue.remove(at: at)
            guard let load = loads[place] else { continue }
            running += 1
            let turn = kept?.all.forgotten
            Task {
                let result: Result<Data, Error>
                do { result = .success(try Self.checked(try await fetch(load.ask, place.side))) } catch { result = .failure(error) }
                running -= 1
                loads[place] = nil
                if !load.waiting.isEmpty {
                    switch result {
                    case .success(let data):
                        if let lasting = load.ask.lasting, let kept, let turn { kept.all.keepReceived(data, lasting, place.side, computer: kept.computer, turn: turn) }
                    case .failure(let failure as PictureFailure) where failure.isFinal: refused[load.ask.place] = failure
                    case .failure: break
                    }
                    for go in load.waiting.values { go.resume(with: result) }
                }
                start()
            }
        }
    }

    /// The size is read before anything is drawn: a small file can claim a very large picture.
    private static func checked(_ data: Data) throws -> Data {
        guard let size = PictureData.size(data), max(size.width, size.height) <= CGFloat(largest) else { throw PictureFailure.unreadable }
        return data
    }
}
