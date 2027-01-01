import CryptoKit
import Foundation
import Observation

/// Video and audio named in a chat: which files they are, how their encrypted copy is opened, and what the screen
/// that plays them shows.
public enum MediaKind: Equatable, Sendable {
    case video
    case audio
}

public struct MediaType: Equatable, Sendable {
    public var kind: MediaKind
    /// Whether the iPhone's player takes it; one it does not can still be shared.
    public var playable: Bool

    private static let videos: Set<String> = ["mp4", "m4v", "mov"]
    private static let audios: Set<String> = ["mp3", "m4a", "aac", "wav", "aif", "aiff", "caf", "flac"]
    private static let otherVideos: Set<String> = ["webm"]
    private static let otherAudios: Set<String> = ["ogg", "oga", "opus"]
    static let extensions = videos.union(audios).union(otherVideos).union(otherAudios)

    /// By the name: computers that do not know these files yet call them `application/octet-stream`.
    public static func of(_ path: String) -> MediaType? {
        let name = path.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last.map(String.init) ?? path
        guard let dot = name.lastIndex(of: "."), dot > name.startIndex else { return nil }
        let end = name[name.index(after: dot)...].lowercased()
        if videos.contains(end) { return MediaType(kind: .video, playable: true) }
        if audios.contains(end) { return MediaType(kind: .audio, playable: true) }
        if otherVideos.contains(end) { return MediaType(kind: .video, playable: false) }
        if otherAudios.contains(end) { return MediaType(kind: .audio, playable: false) }
        return nil
    }

    /// The computer's type wins when it names one; the name decides otherwise.
    public static func of(_ path: String, mime: String) -> MediaType {
        let named = of(path)
        let mime = mime.lowercased()
        let kind: MediaKind? = mime.hasPrefix("video/") ? .video : mime.hasPrefix("audio/") ? .audio : nil
        guard let kind else { return named ?? MediaType(kind: .video, playable: true) }
        let unplayable = ["video/webm", "audio/webm", "audio/ogg", "video/ogg", "audio/opus"].contains(mime)
        return MediaType(kind: kind, playable: !unplayable && named?.playable != false)
    }
}

/// A decrypted file on the phone, in a folder of its own that is deleted with it.
public struct MediaFile: Equatable, Sendable {
    public var url: URL
    public var size: Int
    public var mime: String
    public init(url: URL, size: Int, mime: String) {
        self.url = url
        self.size = size
        self.mime = mime
    }
}

public enum MediaProgress: Equatable, Sendable {
    /// The computer is reading the file and sending it, encrypted, to the server. Nothing comes to the phone yet.
    case preparing
    case downloading(received: Int, total: Int)
    /// Everything is here and is being decrypted and checked.
    case opening
}

public enum MediaFailure: Error, Equatable, Sendable {
    case tooLarge
    case missing
    /// A read-only phone, and a file outside the shared projects.
    case outside
    case hidden
    case offline
    case busy
    /// The computer is too old to send files this way.
    case notOffered
    case signedOut
    case network
    /// What arrived is not what the computer announced.
    case damaged
    case noSpace
    /// The computer said why in words of its own.
    case refused(String)

    public static let maxBytes = 64 * 1024 * 1024

    /// What `file.prepare` answered in place of a file.
    public static func from(code: String, message: String) -> MediaFailure {
        switch code {
        case "too_large": .tooLarge
        case "not_found": .missing
        case "forbidden", "not_selected": .outside
        case "path_denied": .hidden
        case "busy", "rate_limited": .busy
        case "unsupported", "unknown_method", "method_not_found": .notOffered
        default: .refused(message.isEmpty ? "The computer could not send it." : message)
        }
    }

    var canRetry: Bool {
        switch self {
        case .offline, .busy, .missing, .network, .damaged, .noSpace, .signedOut, .refused: true
        case .tooLarge, .outside, .hidden, .notOffered: false
        }
    }
}

/// Where a computer's files are fetched for playing.
@MainActor
public protocol MediaBackend: Backend {
    /// The file, decrypted into a protected temporary folder. Throws `MediaFailure` or `CancellationError`.
    func media(_ ref: FileRef, progress: @escaping @MainActor @Sendable (MediaProgress) -> Void) async throws -> MediaFile
    /// Downloads count against a data plan now.
    var onMobileData: Bool { get }
}

extension AppStore {
    var mediaBackend: (any MediaBackend)? { backend as? any MediaBackend }
}

/// The temporary files of the media screens. They are under the folder of shared files, which is emptied when the app
/// starts and when the account is left.
public enum MediaFolder {
    /// A new folder, and in it the file's own name, which is the one the share sheet shows.
    public static func file(named name: String) throws -> URL {
        let folder = ShareFile.folder.appendingPathComponent("media-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var safe = name.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last.map(String.init) ?? "file"
        if safe.hasPrefix(".") { safe = "file" + safe }
        return folder.appendingPathComponent(safe)
    }

    public static func remove(_ file: URL) {
        let folder = file.deletingLastPathComponent()
        guard folder.lastPathComponent.hasPrefix("media-") else { return }
        try? FileManager.default.removeItem(at: folder)
    }
}

/// Opens the sealed object of `file.prepare` (crates/monocode-core/src/mobile/file_transfer/crypto.rs): AES-256-GCM
/// in chunks, each bound to its place. One chunk is in memory at a time.
public struct TransferCipher: Sendable {
    public static let tagBytes = 16
    private static let maxChunk = 8 * 1024 * 1024

    private let key: SymmetricKey
    private let prefix: Data
    public let chunkBytes: Int

    public init(key: String, nonce: String, chunkBytes: Int) throws {
        guard let raw = Data(base64Encoded: key), raw.count == 32, let prefix = Data(base64Encoded: nonce), prefix.count == 8,
              chunkBytes > 0, chunkBytes <= Self.maxChunk else { throw MediaFailure.damaged }
        self.key = SymmetricKey(data: raw)
        self.prefix = prefix
        self.chunkBytes = chunkBytes
    }

    public func chunks(_ size: Int) -> Int { max(1, (size + chunkBytes - 1) / chunkBytes) }
    public func sealedLength(_ size: Int) -> Int { size + chunks(size) * Self.tagBytes }

    private static func number(_ value: Int) -> Data { withUnsafeBytes(of: UInt32(value).bigEndian) { Data($0) } }

    private func aad(_ index: Int, last: Bool) -> Data { Data("mt1".utf8) + Self.number(index) + Data([last ? 1 : 0]) }

    func seal(_ plain: Data, index: Int, last: Bool) throws -> Data {
        let box = try AES.GCM.seal(plain, using: key, nonce: AES.GCM.Nonce(data: prefix + Self.number(index)), authenticating: aad(index, last: last))
        return box.ciphertext + box.tag
    }

    private func open(_ sealed: Data, index: Int, last: Bool) throws -> Data {
        guard sealed.count >= Self.tagBytes else { throw MediaFailure.damaged }
        do {
            let box = try AES.GCM.SealedBox(
                nonce: AES.GCM.Nonce(data: prefix + Self.number(index)),
                ciphertext: sealed.prefix(sealed.count - Self.tagBytes), tag: sealed.suffix(Self.tagBytes))
            return try AES.GCM.open(box, using: key, authenticating: aad(index, last: last))
        } catch {
            throw MediaFailure.damaged
        }
    }

    /// Decrypts the file `sealed` into `plain` and checks it against the size and the SHA-256 the computer announced.
    /// On any failure nothing is left at `plain`.
    public func open(_ sealed: URL, into plain: URL, size: Int, sha256: String) throws {
        do {
            guard (try FileManager.default.attributesOfItem(atPath: sealed.path)[.size] as? Int) == sealedLength(size) else { throw MediaFailure.damaged }
            // Readable while a player has it open and the phone is locked meanwhile; not opened anew until unlocked.
            guard FileManager.default.createFile(atPath: plain.path, contents: nil, attributes: [.protectionKey: FileProtectionType.completeUnlessOpen]) else { throw MediaFailure.noSpace }
            let input = try FileHandle(forReadingFrom: sealed)
            defer { try? input.close() }
            let output = try FileHandle(forWritingTo: plain)
            defer { try? output.close() }
            var hash = SHA256()
            let count = chunks(size)
            for index in 0..<count {
                try Task.checkCancellation()
                try autoreleasepool {
                    let last = index == count - 1
                    let length = (last ? size - index * chunkBytes : chunkBytes) + Self.tagBytes
                    guard let piece = try input.read(upToCount: length), piece.count == length else { throw MediaFailure.damaged }
                    let open = try open(piece, index: index, last: last)
                    hash.update(data: open)
                    do { try output.write(contentsOf: open) } catch { throw MediaFailure.noSpace }
                }
            }
            guard hash.finalize().map({ String(format: "%02x", $0) }).joined() == sha256 else { throw MediaFailure.damaged }
        } catch {
            try? FileManager.default.removeItem(at: plain)
            throw error
        }
    }
}

/// What a media screen shows. It owns the download and the file: `close` ends both.
@MainActor
@Observable
public final class MediaModel {
    public enum Phase: Equatable {
        case preparing
        case downloading(received: Int, total: Int)
        case opening
        case ready(MediaFile)
        /// It is here, but the iPhone cannot play it.
        case unplayable(MediaFile)
        case cancelled
        case failed(MediaFailure)
    }

    public private(set) var phase: Phase = .preparing
    /// Of the file, once the computer said it.
    public private(set) var size: Int?
    @ObservationIgnored private var task: Task<Void, Never>?
    /// The download that may write; one that was cancelled or replaced may not.
    @ObservationIgnored private var turn = 0
    @ObservationIgnored private(set) var started = false
    @ObservationIgnored private var held: URL?

    public init() {}

    deinit {
        task?.cancel()
        if let held { MediaFolder.remove(held) }
    }

    public var file: MediaFile? {
        switch phase {
        case .ready(let file), .unplayable(let file): file
        default: nil
        }
    }

    public var isLoading: Bool {
        switch phase {
        case .preparing, .downloading, .opening: true
        default: false
        }
    }

    public func start(_ ref: FileRef, backend: (any MediaBackend)?, online: Bool) {
        stop()
        started = true
        guard let backend, online else {
            phase = .failed(.offline)
            return
        }
        phase = .preparing
        let turn = self.turn
        task = Task { [weak self] in
            do {
                let file = try await backend.media(ref) { progress in self?.take(progress, turn: turn) }
                guard let self, self.turn == turn else { return MediaFolder.remove(file.url) }
                self.held = file.url
                self.size = file.size
                self.phase = MediaType.of(ref.path, mime: file.mime).playable ? .ready(file) : .unplayable(file)
            } catch {
                guard let self, self.turn == turn else { return }
                self.phase = error is CancellationError ? .cancelled : .failed(error as? MediaFailure ?? .network)
            }
        }
    }

    private func take(_ progress: MediaProgress, turn: Int) {
        guard self.turn == turn, isLoading else { return }
        switch progress {
        case .preparing: phase = .preparing
        case .downloading(let received, let total):
            phase = .downloading(received: received, total: total)
            size = total
        case .opening: phase = .opening
        }
    }

    private func stop() {
        turn += 1
        task?.cancel()
        task = nil
        if let held { MediaFolder.remove(held) }
        held = nil
    }

    public func cancel() {
        guard isLoading else { return }
        stop()
        phase = .cancelled
    }

    /// The player gave up on a file it was handed.
    public func couldNotPlay() {
        if case .ready(let file) = phase { phase = .unplayable(file) }
    }

    /// The screen was left: the download ends and the file is deleted.
    public func close() {
        stop()
        started = false
        phase = .preparing
    }
}
