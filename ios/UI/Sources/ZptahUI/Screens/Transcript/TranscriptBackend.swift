import Foundation

/// What part 3.4 asks of the computer.
@MainActor
public protocol TranscriptBackend: Backend {
    /// Puts the turns before the first one shown at the top of `chat`.
    /// Puts the page before the first message in once it is here and `ready` returns.
    func loadOlder(_ chat: ChatStore, ready: () async -> Void) async
    func document(_ ref: DocumentRef) async throws -> DocumentContent
    /// The file, or one of the pictures it points at.
    func file(_ ref: FileRef, asset: String?) async throws -> FileContent
    /// A JPEG of a picture of the user's own message, no larger than `maxSide`. Throws `PictureFailure`.
    func picture(_ ask: PictureAsk, maxSide: Int) async throws -> Data
    /// A part of a visual was used; the backend replaces the visual's tree in `chat`.
    func dispatch(_ handler: String, _ value: VisualValue, on visual: VisualCard, in chat: ChatStore) async throws
}

extension AppStore {
    var transcript: (any TranscriptBackend)? { backend as? any TranscriptBackend }
}
