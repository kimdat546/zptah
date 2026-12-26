import SwiftUI

extension EnvironmentValues {
    /// The control or row this is in waits for the computer.
    @Entry var isPending = false
}

private struct PendingKey: ViewModifier {
    let key: String
    @Environment(PendingChanges.self) private var changes: PendingChanges?
    @Environment(\.isPending) private var outer

    func body(content: Content) -> some View {
        let waits = changes?.isRunning(key) == true
        content.environment(\.isPending, waits || outer).allowsHitTesting(!waits)
    }
}

extension View {
    /// Waits while the change `key` does: for a menu, whose choices are not our own buttons, and for a row whose
    /// change was made in a sheet.
    func pending(_ key: String) -> some View { modifier(PendingKey(key: key)) }
}

/// A button that knows what its tap started: it waits until that has ended and takes no second tap. Every button style
/// of the app is made of it.
struct WaitingButton<Style: ButtonStyle>: View {
    let configuration: PrimitiveButtonStyleConfiguration
    let style: Style
    @State private var id = UUID()
    @Environment(PendingChanges.self) private var changes: PendingChanges?
    @Environment(\.isPending) private var outer

    var body: some View {
        let waits = outer || changes?.isRunning(from: id) == true
        Button(role: configuration.role) {
            if !waits { Touched.$control.withValue(id) { configuration.trigger() } }
        } label: {
            configuration.label
        }
        .buttonStyle(style)
        .environment(\.isPending, waits)
    }
}

/// What stands at the end of a row, or the spinner in its place.
struct RowMark<Mark: View>: View {
    @ViewBuilder let mark: Mark
    @Environment(\.isPending) private var isPending

    var body: some View {
        if isPending { Spinner().foregroundStyle(Tone.accent).accessibilityLabel("Waiting") } else { mark }
    }
}

/// A short line with a spinner, for a change that runs with nothing else to show it.
private struct WaitingCapsule: View {
    let text: String

    var body: some View {
        HStack(spacing: 10) {
            Spinner().foregroundStyle(Tone.accent)
            Text(text).type(.label)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .background(Tone.raised, in: Capsule())
        .overlay(Capsule().strokeBorder(Tone.rail, lineWidth: 1))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("change-waiting")
    }
}

/// What a change waits for, or why it did not work and what can be done. Under every page and in every sheet.
struct ChangeNotice: View {
    let changes: PendingChanges
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 10) {
            if let problem = changes.problem { card(problem).transition(move) }
            if let waiting = changes.waiting { WaitingCapsule(text: waiting).transition(move) }
        }
        .padding(.horizontal, Metric.margin)
        .frame(maxWidth: 640)
        .animation(.easeOut(duration: 0.2), value: changes.problem?.id)
        .animation(.easeOut(duration: 0.2), value: changes.waiting == nil)
    }

    private var move: AnyTransition { reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity) }

    private func card(_ problem: PendingChanges.Problem) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Icon(.warning).foregroundStyle(Tone.warning).padding(.top, 12).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(problem.title).type(.label)
                Text(problem.message).type(.meta, Tone.soft).lineLimit(6)
                if let action = problem.action, let run = problem.run {
                    Button { changes.closeProblem(); run() } label: { Text(action).type(.label, Tone.accent).frame(minHeight: Metric.touch).contentShape(Rectangle()) }
                        .buttonStyle(PressableStyle())
                }
            }
            .padding(.top, 12)
            .padding(.bottom, problem.action == nil ? 12 : 0)
            .frame(maxWidth: .infinity, alignment: .leading)
            Button { changes.closeProblem() } label: { Icon(.close, size: 18).foregroundStyle(Tone.muted).frame(width: Metric.touch, height: Metric.touch).contentShape(Rectangle()) }
                .buttonStyle(PressableStyle())
                .accessibilityLabel("Close")
        }
        .padding(.leading, 14)
        .background(Tone.raised, in: RoundedRectangle(cornerRadius: Metric.bannerRadius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Metric.bannerRadius, style: .continuous).strokeBorder(Tone.rail, lineWidth: 1))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("change-problem")
    }
}

/// The shape of the rows while a page reads its first data, and after a while whom it waits for.
struct LoadingRows: View {
    var count = 3
    let computer: String
    var fill: Color = Tone.surface
    @State private var slow = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            RowGroup(Array(0..<count), id: \.self, fill: fill) { _ in SkeletonRow() }
            if slow {
                HStack(spacing: 8) {
                    Spinner()
                    Text("Waiting for \(computer)…").type(.meta, Tone.muted)
                }
                .padding(.horizontal, 4)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(slow ? "Loading. Waiting for \(computer)" : "Loading")
        .task {
            try? await Task.sleep(for: .seconds(3))
            if !Task.isCancelled { slow = true }
        }
    }
}
