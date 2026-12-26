import Foundation
import Observation
import SwiftUI

/// Which control was tapped. What the tap starts, also in a `Task`, sees it, so the control that waits is known
/// without a name for each button.
enum Touched {
    @TaskLocal static var control: UUID?
}

/// Everything this phone asked of the computer that has not been answered. The one place that says what is waiting:
/// the buttons, rows and switches read their spinner from it, and `ChangeNotice` its words.
///
/// What was asked is never written into the real data before the computer confirmed it. A page lays `choice` over the
/// data while it waits, so when it fails the old value is back by itself.
@MainActor
@Observable
public final class PendingChanges {
    struct Running {
        let number: Int
        let control: UUID?
        let choice: AnyHashable?
        /// "Archiving the session": shown from the start, for a change whose own button is gone (its sheet closed).
        let doing: String?
        var slow = false
        /// The answer was lost; the computer is asked what it has now.
        var checking = false
        /// Nothing on screen shows this one waiting.
        var unseen: Bool { control == nil && choice == nil }
    }

    struct Problem: Identifiable {
        let id = UUID()
        let key: String
        let title: String
        let message: String
        var action: String?
        var run: (() -> Void)?
    }

    private(set) var running: [String: Running] = [:]
    /// The last change that did not work. It stays until it is closed, tried again or replaced.
    private(set) var problem: Problem?
    /// How long a change waits before the screen says for whom.
    @ObservationIgnored var slowAfter: Duration = .seconds(3)
    @ObservationIgnored var computer: () -> String = { "the computer" }
    @ObservationIgnored private var count = 0

    public init() {}

    func isRunning(_ key: String) -> Bool { running[key] != nil }
    func isRunning(from control: UUID) -> Bool { running.values.contains { $0.control == control } }

    /// What was chosen under `key` and is not confirmed.
    func choice<T: Hashable>(_ key: String, as type: T.Type = T.self) -> T? { running[key]?.choice?.base as? T }

    /// The same for every key that starts with `prefix`, in the order they were chosen.
    func choices<T: Hashable>(under prefix: String, as type: T.Type = T.self) -> [T] {
        running.filter { $0.key.hasPrefix(prefix) }.values.sorted { $0.number < $1.number }.compactMap { $0.choice?.base as? T }
    }

    /// The words under the page while something takes long, or while nothing else on screen shows that it runs.
    var waiting: String? {
        let shown = running.values.filter { $0.slow || $0.checking || $0.doing != nil || $0.unseen }
        guard let latest = shown.max(by: { $0.number < $1.number }) else { return nil }
        if latest.checking { return "No answer yet. Checking \(computer())…" }
        guard let doing = latest.doing else { return "Waiting for \(computer())…" }
        return latest.slow ? "\(doing). Waiting for \(computer())…" : "\(doing)…"
    }

    /// `false` when `key` is waiting already: a second tap does nothing.
    func begin(_ key: String, choice: AnyHashable? = nil, doing: String? = nil) -> Bool {
        guard running[key] == nil else { return false }
        if problem?.key == key { problem = nil }
        count += 1
        let mine = count
        running[key] = Running(number: mine, control: Touched.control, choice: choice, doing: doing)
        if doing != nil { say(waiting) }
        let limit = slowAfter
        Task { [weak self] in
            try? await Task.sleep(for: limit)
            guard let self, self.running[key]?.number == mine else { return }
            self.running[key]?.slow = true
            self.say(self.waiting)
        }
        return true
    }

    func end(_ key: String) { running[key] = nil }

    fileprivate func check(_ key: String) {
        running[key]?.checking = true
        say(waiting)
    }

    /// Runs `body` as waiting. `nil` when it was running already.
    @discardableResult
    func track<T>(_ key: String, choice: AnyHashable? = nil, doing: String? = nil, _ body: () async throws -> T) async rethrows -> T? {
        guard begin(key, choice: choice, doing: doing) else { return nil }
        defer { end(key) }
        return try await body()
    }

    func report(_ title: String, _ message: String, key: String = "", action: String? = nil, run: (() -> Void)? = nil) {
        // A second try waits where the first one did, not on the button of this notice, which goes away.
        let control = Touched.control
        problem = Problem(key: key, title: title, message: message, action: action, run: run.map { run in { Touched.$control.withValue(control) { run() } } })
        say("\(title). \(message)")
    }

    func closeProblem() { problem = nil }

    /// Said once, from here: the notice itself can be on two layers at the same time (a page and the sheet over it).
    private func say(_ words: String?) {
        if let words { AccessibilityNotification.Announcement(words).post() }
    }

    /// Whether the request may have been carried out although its answer never came.
    static func isLost(_ error: any Error) -> Bool {
        if let refused = error as? SendRefused { return refused.code == "timeout" }
        if let failed = error as? URLError { return [.timedOut, .networkConnectionLost].contains(failed.code) }
        return false
    }
}

extension AppStore {
    /// One change on the computer, from the tap to its end. The same for every screen:
    ///
    /// - The tapped control waits, and a second tap does nothing.
    /// - Confirmed: `applied` writes it into the data, `done` is said.
    /// - Refused: the old value is back; the reason is shown with "Try again".
    /// - Answer lost: it may have been done, so it is not sent again. `check` reads what the computer has. Without a
    ///   `check` the user is told to look.
    @discardableResult
    func perform(
        _ key: String, choice: AnyHashable? = nil, doing: String? = nil, done: String? = nil, failed: String,
        retries: Bool = true, check: (() async throws -> Bool)? = nil, applied: (() -> Void)? = nil,
        finished: (((any Error)?) -> Void)? = nil, _ action: @escaping () async throws -> Void
    ) -> Task<Void, Never>? {
        guard changes.begin(key, choice: choice, doing: doing) else { return nil }
        let again: () -> Void = { [weak self] in
            self?.perform(key, choice: choice, doing: doing, done: done, failed: failed, retries: retries, check: check, applied: applied, finished: finished, action)
        }
        return Task {
            do {
                try await action()
                settle(key, done, applied, finished)
            } catch is CancellationError {
                finished?(CancellationError())
                changes.end(key)
            } catch where PendingChanges.isLost(error) {
                await lookAgain(key, failed: failed, retries: retries, check: check, applied: applied, finished: finished, done: done, error: error, again: again)
            } catch {
                finished?(error)
                changes.end(key)
                report(error, failed: failed, key: key, retry: retries ? again : nil)
            }
        }
    }

    private func settle(_ key: String, _ done: String?, _ applied: (() -> Void)?, _ finished: (((any Error)?) -> Void)?) {
        // The confirmed value first, then the end of the wait, so that the old one does not show in between.
        applied?()
        finished?(nil)
        changes.end(key)
        if let done { succeeded = done; toast = done }
    }

    /// The answer was lost: what the computer has now decides.
    private func lookAgain(
        _ key: String, failed: String, retries: Bool, check: (() async throws -> Bool)?, applied: (() -> Void)?,
        finished: (((any Error)?) -> Void)?, done: String?, error: any Error, again: @escaping () -> Void
    ) async {
        guard let check else {
            finished?(error)
            changes.end(key)
            report(error, failed: failed, key: key)
            return
        }
        changes.check(key)
        do {
            if try await check() { return settle(key, done, applied, finished) }
            finished?(error)
            changes.end(key)
            changes.report(failed, "\(computer.name) did not answer in time and has not changed it.", key: key, action: retries ? "Try again" : nil, run: retries ? again : nil)
        } catch is CancellationError {
            finished?(error)
            changes.end(key)
        } catch {
            finished?(error)
            changes.end(key)
            // The check may know more than that nothing came back.
            let why = "\((error as? BackendError)?.errorDescription ?? "\(computer.name) does not answer.") It may have been done."
            changes.report("Could not confirm the change", why, key: key, action: "Check again") { [weak self] in
                guard let self, self.changes.begin(key) else { return }
                Task {
                    await self.lookAgain(key, failed: failed, retries: retries, check: check, applied: applied, finished: finished, done: done, error: error, again: again)
                }
            }
        }
    }

    /// Runs what a button asked for while the button waits. For what says its own result: a page that reads again, an
    /// answer, a message.
    func wait(_ key: String, doing: String? = nil, _ body: @escaping () async -> Void) {
        guard changes.begin(key, doing: doing) else { return }
        Task {
            await body()
            changes.end(key)
        }
    }

    /// Says why something did not work. After a lost answer it says that instead, and offers no second try.
    func report(_ error: any Error, failed: String, key: String = "", retry: (() -> Void)? = nil) {
        if error is CancellationError { return }
        if PendingChanges.isLost(error) {
            changes.report("No answer from \(computer.name)", "It may have been done. Look there before you try again.", key: key)
        } else {
            changes.report(failed, error.localizedDescription, key: key, action: retry == nil ? nil : "Try again", run: retry)
        }
    }

    /// Whether the computer still has what a change was about, as it says it now.
    func reread() async throws {
        guard let backend else { throw BackendError(cannotChange) }
        try await backend.reread()
    }

    /// An action of a chat, whose failure the chat says itself.
    func run(_ key: String, in chat: ChatStore, _ action: @escaping () async throws -> Void) {
        wait(chat.key(key)) { await chat.run(action) }
    }

    var cannotChange: String { "\(computer.name) cannot be changed from here now" }
}

extension ChatStore {
    /// A key for `PendingChanges`, the same for every page of this chat.
    func key(_ part: String) -> String { "chat/\(ref.kind)/\(ref.id)/\(part)" }
}
