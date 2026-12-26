import Foundation
import ZptahUI

/// How the invented computer answers a change, for the states a real one is rarely in when somebody looks.
public enum SampleAnswer: String, Sendable {
    case ok
    /// It says no.
    case refuse
    /// No answer, and nothing was done.
    case lost
    /// No answer, but it was done.
    case lostButDone
    /// No answer, and it does not answer a question about it either.
    case silent
}

extension SampleBackend {
    /// One change: waits, answers as `sampleAnswers` says (one per change, then always `ok`), and does it or not.
    func answered(_ make: () throws -> Void) async throws {
        let answer = sampleAnswers.isEmpty ? .ok : sampleAnswers.removeFirst()
        sampleAsked += 1
        if sampleAnswerAfter > .zero { try await Task.sleep(for: sampleAnswerAfter) }
        sampleSilent = answer == .silent
        switch answer {
        case .ok: try make()
        case .refuse: throw SendRefused(code: "busy", message: "\(store.computer.name) is installing an update.")
        case .lost, .silent: throw SendRefused(code: "timeout")
        case .lostButDone:
            try make()
            throw SendRefused(code: "timeout")
        }
    }

    /// One read of a page, named for `-readsFail` and `-readsHang`.
    func reading(_ name: String) async throws {
        if sampleReadsHang.contains(name) { try await Task.sleep(for: .seconds(3600)) }
        guard let at = sampleReadsFail.firstIndex(of: name) else { return }
        sampleReadsFail.remove(at: at)
        throw BackendError("\(store.computer.name) did not answer.")
    }

    /// A read, which fails while the computer is silent.
    func readable() throws {
        if sampleSilent { throw SendRefused(code: "timeout") }
    }

    /// The computer runs this chat with what `chat` shows.
    func setSample(_ chat: ChatStore) { monoCatalogs[chat.ref.id] = chat.catalog }

    public func reread() async throws { try readable() }
}
