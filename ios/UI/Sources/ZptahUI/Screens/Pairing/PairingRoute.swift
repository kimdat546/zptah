import SwiftUI

/// The pages of part 3.2 that open on top of the tabs. The rest of the part comes before there is a computer, or
/// stands in its place, and takes values instead of the store.
public enum PairingRoute: Hashable, Sendable {
    case pair
    case selection
}

struct PairingDestination: View {
    let store: AppStore
    let route: PairingRoute

    var body: some View {
        switch route {
        case .pair: PairPage(store: store)
        case .selection: SelectionSettingsScreen(store: store)
        }
    }
}

/// Only a backend that can pair leads here, and only the sample one can.
private struct PairPage: View {
    let store: AppStore
    @State private var code = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScanScreen(code: $code, back: { dismiss() }, done: { store.toast = "Sample: pair \(code)" }) { Color.clear }
            .swipeToGoBack()
    }
}

/// S137: asking the computer for Control, and what came of it. The computer decides; this only says where to look.
struct ControlRequestSheet: View {
    let store: AppStore

    private var denied: Bool { store.controlAsk == .denied }
    private var refused: Bool { store.controlAsk == .refused || denied }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                Group { if refused { Icon(.cancelCircle, size: 28).foregroundStyle(Tone.danger) } else { Spinner(size: 28).foregroundStyle(Tone.accent) } }
                    .frame(width: 64, height: 64)
                    .background(refused ? Tone.dangerFill : Tone.accentFill, in: Circle())
                    .padding(.top, 16)
                    .accessibilityHidden(true)
                Text(denied ? "Control was denied" : refused ? "Control was not given" : "Confirm on \(store.computer.name)").type(.title).padding(.top, 16).accessibilityAddTraits(.isHeader)
                Text(denied ? "\(store.computer.name) said no.\nThis phone can still only read." : refused ? "The request was closed.\nThis phone can still only read." : "Open zptah there and approve\nmore access for this phone.").type(.body, Tone.muted).padding(.top, 10)
                VStack(spacing: 0) {
                    ListRow(icon: .shield, title: refused ? "Asked for" : "Asking for", value: "Control", trailing: .none)
                    if let phone = store.controlRequest?.fingerprint, !phone.isEmpty {
                        RowDivider()
                        ListRow(icon: .fingerprint, title: "This phone", value: grouped(phone), trailing: .none)
                    }
                }
                .background(Tone.raised, in: RoundedRectangle(cornerRadius: Metric.groupRadius, style: .continuous))
                .padding(.top, 20)
                Button { store.askForControl() } label: { Label { Text("Ask again") } icon: { Icon(.refresh, size: 18) } }
                    .buttonStyle(PillButtonStyle(variant: .secondary, height: 50))
                    .disabled(!store.canAskForControl)
                    .padding(.top, 16)
                Button("Keep read only") { store.keepReadOnly() }.buttonStyle(PillButtonStyle(variant: .ghost)).padding(.top, 10)
            }
            .multilineTextAlignment(.center)
            .padding(.horizontal, Metric.margin)
            .padding(.bottom, 16)
        }
        .scrollBounceBehavior(.basedOnSize)
    }
}
