import SwiftUI

/// S170, and S172 when the Chief is off.
struct ChiefDetailsScreen: View {
    let store: AppStore
    @State private var profile: ChiefProfile?
    @State private var machines: [ChiefMachine] = []
    @State private var off = false
    @State private var failure: String?
    @State private var naming = false
    /// Holds the models the Chief can run.
    @State private var box = ChatStore(ChatRef(.mono, id: Chief.id, title: "Chief"))

    var body: some View {
        let name = profile?.name ?? store.chief?.name ?? "Chief"
        Page(title: name, subtitle: off ? store.computer.name : "Beta · \(store.computer.name)",
             action: off ? nil : (.refresh, "Refresh", { store.wait("read/chief", load) })) {
            if off {
                unavailable
            } else if let profile {
                content((store.changes.choices(under: "chief/set/", as: ChiefChange.self) + store.changes.choices(under: "chief/set/", as: [ChiefChange].self).flatMap { $0 })
                    .reduce(profile) { $0.applying($1) })
            } else if let failure {
                Banner(icon: .warning, title: "Could not load", subtitle: failure, style: .danger, action: "Try again") { store.wait("read/chief", load) }
            } else {
                HStack(spacing: 8) { Spinner(); Text("Asking \(store.computer.name)…").type(.meta, Tone.muted) }.frame(maxWidth: .infinity, minHeight: 60)
            }
        }
        .task { await load() }
        .bottomSheet(isPresented: $naming, height: 420) {
            if let profile { ChiefNameSheet(profile: profile) { naming = false; rename($0) } }
        }
    }

    private func load() async {
        guard let backend = store.chiefBackend else { failure = "Not available on this computer."; return }
        failure = nil
        do {
            let loaded = try await backend.chiefProfile()
            off = loaded == nil
            profile = loaded
        } catch {
            failure = error.localizedDescription
            return
        }
        guard !off else { return }
        machines = (try? await backend.chiefMachineList()) ?? []
        try? await store.composer?.loadCatalog(box)
    }

    private var unavailable: some View {
        VStack(spacing: 0) {
            PixelMono(store.chief?.look ?? MonoLook(.rocket, MonoLook.orange), size: 88).padding(.top, 83)
            Text("The Chief is off").type(.title).padding(.top, 24).accessibilityAddTraits(.isHeader)
            Text("Turn it on in zptah on \(store.computer.name).\nIt is also hidden when this phone sees\nonly some of your projects.")
                .type(.body, Tone.muted).multilineTextAlignment(.center).padding(.top, 8)
            if store.chiefBackend?.offersPhoneSelection == true {
                Button { store.path.append(.pairing(.selection)) } label: {
                    HStack(spacing: 8) { Icon(.folder, size: 18); Text("Change what this phone sees") }
                }
                .buttonStyle(PillButtonStyle(variant: .secondary, height: 50))
                .padding(.top, 24)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func content(_ profile: ChiefProfile) -> some View {
        let control = store.canAnswerNow
        return VStack(alignment: .leading, spacing: 0) {
            VStack(spacing: 0) {
                PixelMono(profile.look, size: 72)
                Text(profile.name).type(.title).padding(.top, 14).accessibilityAddTraits(.isHeader)
                Text(profile.status).type(.body, Tone.muted)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 2)
            Card {
                ListRow(icon: .computer, title: "Runs on", value: store.computer.name, trailing: .none)
                if !profile.runsWith.isEmpty {
                    RowDivider()
                    ListRow(icon: .account, title: profile.runsWithTitle, value: profile.runsWith, trailing: .none)
                }
                RowDivider()
                ListRow(icon: .arrowUp, title: "Send from this phone", value: profile.allowsSend ? "On" : "Off", trailing: .none)
                if !machines.isEmpty {
                    RowDivider()
                    Button { store.path.append(.chief(.machines)) } label: { ListRow(icon: .link, title: "Other machines", value: "\(machines.count)") }
                        .buttonStyle(RowButtonStyle())
                }
            }
            .padding(.top, 14)
            if control {
                Card {
                    Button { naming = true } label: { ListRow(icon: .palette, title: "Name and look", value: profile.name) }
                        .buttonStyle(RowButtonStyle())
                        .pending("chief/set/name")
                    RowDivider()
                    model(profile)
                    RowDivider()
                    SwitchRow(icon: .bell, title: "Tell me when delivered",
                              isOn: Binding(get: { profile.tellsWhenDelivered }, set: { save(.tellsWhenDelivered($0)) }))
                }
                .padding(.top, 18)
            }
            FootNote("Turn the Chief on or off on the computer.").padding(.top, 18)
        }
    }

    private func model(_ profile: ChiefProfile) -> some View {
        let models = box.catalog?.models ?? []
        let value = profile.model.map { id in models.first { $0.id == id }?.name ?? id } ?? "App default"
        return Menu {
            Button("App default") { save(.model(nil)) }
            ForEach(models) { model in
                Button { save(.model(model.id)) } label: {
                    if model.id == profile.model { Label(model.name, systemImage: "checkmark") } else { Text(model.name) }
                }
            }
        } label: {
            ListRow(icon: .sparkle, title: "Model", value: value)
        }
        .pending("chief/set/model")
    }

    /// Reads the Chief again, to see whether the changes were made.
    private func has(_ changed: [ChiefChange], _ backend: any ChiefBackend) async throws -> Bool {
        guard let now = try await backend.chiefProfile() else { throw BackendError("The Chief is off") }
        profile = now
        return changed.allSatisfy { now.applying($0) == now }
    }

    private func rename(_ changed: [ChiefChange]) {
        guard store.canAnswerNow, let backend = store.chiefBackend, !changed.isEmpty else { return }
        store.perform("chief/set/name", choice: changed, failed: "The name and look were not saved", check: { try await has(changed, backend) }) {
            for change in changed { profile = try await backend.updateChief(change) }
        }
    }

    private func save(_ change: ChiefChange) {
        guard store.canAnswerNow, let backend = store.chiefBackend else { store.toast = store.cannotChange; return }
        store.perform("chief/set/\(change.field)", choice: change, failed: "The Chief was not changed", check: { try await has([change], backend) }) {
            profile = try await backend.updateChief(change)
        }
    }
}

private struct ChiefNameSheet: View {
    /// With what was changed, nothing on Cancel. The page saves it and shows it waiting.
    let close: ([ChiefChange]) -> Void
    @State private var name: String
    @State private var look: MonoLook
    private let was: ChiefProfile
    @FocusState private var typing: Bool

    init(profile: ChiefProfile, close: @escaping ([ChiefChange]) -> Void) {
        self.close = close
        was = profile
        _name = State(initialValue: profile.name)
        _look = State(initialValue: profile.look)
    }

    var body: some View {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        SheetScaffold(title: "Name and look", done: "Save", canDone: !trimmed.isEmpty, cancel: ("Cancel", { close([]) }), onDone: save) {
            MonoLookPicker(name: $name, look: $look, focus: $typing)
        }
    }

    private func save() {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        close((trimmed != was.name ? [.name(trimmed)] : []) + (look != was.look ? [.look(look)] : []))
    }
}
