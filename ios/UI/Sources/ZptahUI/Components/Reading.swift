import SwiftUI

/// Why something could not be read, in words, and whether reading it again can help.
public struct ReadProblem: Equatable, Sendable {
    public var message: String
    public var canRetry: Bool

    public init(_ message: String, canRetry: Bool = true) {
        self.message = message
        self.canRetry = canRetry
    }

    /// `nil` for a read that was only given up, as when its page closed: that is no news.
    public init?(_ error: any Error) {
        if error is CancellationError || (error as? URLError)?.code == .cancelled { return nil }
        self.init(error.localizedDescription, canRetry: (error as? FileFailure)?.canRetry ?? true)
    }
}

/// What a page shows of something it reads: the wait, why it failed with "Try again", or what is here. What is here
/// stays through a later read that fails, and says so.
struct Reading<Content: View, Waiting: View>: View {
    let store: AppStore
    /// Its name in `PendingChanges`, so that "Try again" waits.
    let key: String
    let isHere: Bool
    let problem: ReadProblem?
    var title = "Could not load"
    var icon: IconName = .warning
    let read: () async -> Void
    @ViewBuilder let content: () -> Content
    @ViewBuilder let waiting: () -> Waiting

    var body: some View {
        if isHere {
            if let problem { StaleNotice(store: store, key: key, problem: problem, read: read).padding(.bottom, 14) }
            content()
        } else if let problem {
            ReadFailure(store: store, key: key, title: title, icon: icon, problem: problem, read: read)
        } else {
            waiting()
        }
    }
}

extension Reading where Waiting == LoadingRows {
    /// Waits with the shape of `rows` rows.
    init(store: AppStore, key: String, isHere: Bool, problem: ReadProblem?, title: String = "Could not load", rows: Int, from: String? = nil, fill: Color = Tone.surface,
         read: @escaping () async -> Void, @ViewBuilder content: @escaping () -> Content) {
        self.init(store: store, key: key, isHere: isHere, problem: problem, title: title, read: read, content: content) {
            LoadingRows(count: rows, computer: from ?? store.computer.name, fill: fill)
        }
    }
}

/// In place of what could not be read.
struct ReadFailure: View {
    let store: AppStore
    let key: String
    var title = "Could not load"
    var icon: IconName = .warning
    let problem: ReadProblem
    var top: CGFloat = 60
    var variant: PillButtonStyle.Variant = .secondary
    let read: () async -> Void

    var body: some View {
        VStack(spacing: 24) {
            EmptyState(icon: icon, iconColor: Tone.warning, title: title, message: problem.message)
            if problem.canRetry { WideButton(label: "Try again", icon: .refresh, variant: variant) { store.wait(key, read) } }
        }
        .padding(.top, top)
    }
}

/// Above what was read before, when reading it again failed.
struct StaleNotice: View {
    let store: AppStore
    let key: String
    var title = "This may be out of date"
    let problem: ReadProblem
    let read: () async -> Void

    var body: some View {
        Banner(icon: .warning, title: title, subtitle: problem.message, style: .warning, action: problem.canRetry ? "Retry" : nil,
               run: problem.canRetry ? { store.wait(key, read) } : nil)
    }
}
