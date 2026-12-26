import SwiftUI

/// A page that reads something from the computer first: a spinner, then the content, or what went wrong.
struct Loading<Value: Sendable, Content: View>: View {
    let store: AppStore
    /// The page reads again when this changes.
    var key: Int = 0
    let load: (any MonosBackend) async throws -> Value
    @Binding var value: Value?
    @ViewBuilder let content: (Value) -> Content
    @State private var failure: String?
    @State private var again = 0

    var body: some View {
        Group {
            if let value {
                content(value)
            } else if let failure {
                Banner(icon: .warning, title: "Could not load", subtitle: failure, style: .danger, action: "Try again") { again += 1 }
            } else {
                HStack(spacing: 8) {
                    Spinner()
                    Text("Asking \(store.computer.name)…").type(.meta, Tone.muted)
                }
                .frame(maxWidth: .infinity, minHeight: 44)
            }
        }
        .task(id: [key, again]) {
            guard let backend = store.monosBackend else { failure = "Not available on this computer."; return }
            failure = nil
            do {
                let loaded = try await load(backend)
                if !Task.isCancelled { value = loaded }
            } catch {
                if !Task.isCancelled { failure = error.localizedDescription }
            }
        }
    }
}

/// One surface around rows that are not from one list, with the dividers between them.
struct Card<Content: View>: View {
    var radius: CGFloat = Metric.groupRadius
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 0) { content }
            .background(Tone.surface)
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
    }
}

/// The line between two rows of a `Card`.
struct RowDivider: View {
    var body: some View {
        Rectangle().fill(Tone.border).frame(height: 1).padding(.leading, Metric.rowInset).padding(.vertical, -0.5).zIndex(1)
    }
}

/// A row with a switch.
struct SwitchRow: View {
    let icon: IconName
    let title: String
    var subtitle: String?
    var iconColor: Color = Tone.text
    let isOn: Binding<Bool>

    var body: some View {
        Toggle(isOn: isOn) {
            HStack(spacing: 14) {
                Icon(icon).foregroundStyle(iconColor)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).type(.row)
                    if let subtitle { Text(subtitle).type(.meta, Tone.muted) }
                }
            }
        }
        .toggleStyle(PillToggleStyle())
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .frame(minHeight: subtitle == nil ? 54 : 66)
    }
}

/// A line of small print under a group.
struct FootNote: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).type(.meta, Tone.muted).frame(maxWidth: .infinity, alignment: .leading) }
}

extension AppStore {
    /// Runs one change to a Mono. The open pages of the Mono read again when it has ended.
    @discardableResult
    func monoChange(_ key: String, choice: AnyHashable? = nil, doing: String? = nil, done: String? = nil, failed: String,
                    check: ((any MonosBackend) async throws -> Bool)? = nil, applied: (() -> Void)? = nil,
                    _ action: @escaping (any MonosBackend) async throws -> Void) -> Task<Void, Never>? {
        guard canAnswerNow, let backend = monosBackend else { toast = cannotChange; return nil }
        return perform(key, choice: choice, doing: doing, done: done, failed: failed, check: check.map { check in { try await check(backend) } },
                       applied: applied, finished: { [weak self] _ in self?.monoChanges += 1 }) { try await action(backend) }
    }

    /// Changes settings of a Mono, in order. They show at once on its page, laid over what the computer has.
    @discardableResult
    func updateMono(_ id: String, _ changed: [MonoChange], failed: String, applied: (() -> Void)? = nil) -> Task<Void, Never>? {
        guard let first = changed.first else { return nil }
        return monoChange("mono/\(id)/\(first.field)", choice: changed, failed: failed, check: { [weak self] backend in
            guard let self else { return false }
            try await self.reread()
            let now = try await backend.details(of: id)
            return changed.allSatisfy { change in now.applying(change) == now && self.mono(id).map { $0.applying(change) == $0 } == true }
        }, applied: applied) { backend in
            for change in changed { try await backend.update(change, mono: id) }
        }
    }

    /// What was chosen for this Mono and is on its way.
    func chosen(for mono: String) -> [MonoChange] { changes.choices(under: "mono/\(mono)/", as: [MonoChange].self).flatMap { $0 } }
}

extension View {
    /// Keeps a page true to the computer: it reads again after each change from this phone, and every few seconds for
    /// what is changed at the computer, which says nothing about a Mono's model, access or heartbeat by itself.
    func keepsReading(_ store: AppStore, every seconds: Double, _ read: @escaping () async -> Void) -> some View {
        task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(seconds))
                if !Task.isCancelled, store.canAnswerNow { await read() }
            }
        }
        .onChange(of: store.monoChanges) { Task { await read() } }
    }
}
