import SwiftUI

/// S49: the settings of a Mono. Every change is saved as it is made.
struct MonoEditScreen: View {
    let store: AppStore
    let mono: String
    @State private var details: MonoDetails?
    @State private var reload = 0
    /// Counts the reads and the changes confirmed here, so that an answer that comes late does not undo a newer one.
    @State private var reads = 0
    @State private var sheet: Picker?
    /// Holds the model, account and access of the Mono's chat.
    @State private var box: ChatStore

    enum Picker: String, Identifiable { case name, model, projects; var id: String { rawValue } }

    init(store: AppStore, mono: String) {
        self.store = store
        self.mono = mono
        _box = State(initialValue: ChatStore(ChatRef(.mono, id: mono, title: store.mono(mono)?.name ?? "Mono")))
    }

    var body: some View {
        let summary = store.mono(mono).map { store.chosen(for: mono).reduce($0) { $0.applying($1) } }
        Page(title: "Edit Mono", subtitle: "Saves as you change it") {
            if let summary {
                Loading(store: store, key: reload, load: { try await $0.details(of: mono) }, value: $details) { details in
                    content(summary, store.chosen(for: mono).reduce(details) { $0.applying($1) })
                }
            } else {
                MonoBanner(kind: .unavailable)
            }
        }
        .disabled(!store.canAnswerNow)
        .task {
            guard let composer = store.composer else { return }
            try? await composer.loadCatalog(box)
        }
        .keepsReading(store, every: 6) { await reread() }
        .bottomSheet(item: $sheet, height: { $0 == .model ? 772 : 560 }) { picker in
            switch picker {
            case .name: if let summary { MonoNameSheet(store: store, mono: summary) { sheet = nil } }
            case .model: ModelSheet(store: store, chat: box) { sheet = nil }
            case .projects: projectsSheet
            }
        }
    }

    private func content(_ summary: MonoSummary, _ details: MonoDetails) -> some View {
        let catalog = store.catalog(of: box)
        return VStack(alignment: .leading, spacing: 0) {
            Card {
                button("Name", .edit, summary.name) { sheet = .name }.pending(key("name"))
                if let catalog {
                    RowDivider()
                    MonoModelRows(chat: box, catalog: catalog, model: catalog.modelLabel, account: catalog.accountLabel, access: catalog.access,
                                  openModel: { sheet = .model }, chooseAccess: { configure(.access($0)) },
                                  chooseFullAccess: { store.monoSheet = .fullAccess(summary) })
                    RowDivider()
                    subsessions(summary, details, catalog)
                } else {
                    RowDivider()
                    ListRow(icon: .sparkle, title: "Model").environment(\.isPending, true)
                }
            }
            if details.heartbeatMinutes != nil || details.acceptsPeerMessages != nil {
                SectionLabel(title: "On its own").padding(.top, 18)
                Card {
                    if let minutes = details.heartbeatMinutes {
                        Menu {
                            ForEach([0] + details.heartbeatIntervals, id: \.self) { value in
                                Button(Self.interval(value)) { if value != minutes { save(.heartbeat(value)) } }
                            }
                        } label: {
                            ListRow(icon: .heart, title: "Heartbeat", subtitle: "Looks for work when nobody writes", value: Self.interval(minutes))
                        }
                        .pending(key("heartbeat"))
                    }
                    if details.heartbeatMinutes != nil, details.acceptsPeerMessages != nil { RowDivider() }
                    if let accepts = details.acceptsPeerMessages {
                        SwitchRow(icon: .people, title: "Messages from other Monos", subtitle: "Your instructions come first",
                                  isOn: Binding(get: { accepts }, set: { save(.acceptsPeerMessages($0)) }))
                    }
                }
            }
            if !details.hardRules.isEmpty {
                SectionLabel(title: details.hardRules.count == 1 ? "Hard rule" : "Hard rules").padding(.top, 18)
                RowGroup(details.hardRules) { rule in ListRow(icon: .card, title: rule.title, subtitle: rule.note, trailing: .none) }
            }
            Card {
                button("Projects", .folder, "\(details.projectIds.count)") { sheet = .projects }
                if let browser = details.browserLabel {
                    RowDivider()
                    button("Browser", .globe, browser) { store.path.append(.monos(.browser(mono: mono))) }
                }
            }
            .padding(.top, 18)
        }
    }

    private func button(_ title: String, _ icon: IconName, _ value: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { ListRow(icon: icon, title: title, value: value) }.buttonStyle(RowButtonStyle())
    }

    private func subsessions(_ summary: MonoSummary, _ details: MonoDetails, _ catalog: ModelCatalog) -> some View {
        let same = "Same as \(summary.name)"
        let value = details.subsessionsModel.map { id in catalog.models.first { $0.id == id }?.name ?? id }
        return Menu {
            Button(same) { save(.subsessionsInherit) }
            ForEach(catalog.models) { model in
                Button(model.name) { save(.subsessions(harness: model.harness, model: model.id)) }
            }
        } label: {
            ListRow(icon: .terminal, title: "Sessions it starts", value: value ?? same)
        }
        .pending(key("subsessions"))
    }

    private var projectsSheet: some View {
        SheetScaffold(title: "Projects", onDone: { sheet = nil }) {
            RowGroup(store.projectList) { project in
                let on = details.map { store.chosen(for: mono).reduce($0) { $0.applying($1) } }?.projectIds.contains(project.id) == true
                Button { save(on ? .removeProject(project.id) : .addProject(project.id)) } label: {
                    ListRow(icon: .folder, title: project.name, trailing: .check(on))
                }
                .buttonStyle(RowButtonStyle())
            }
        }
    }

    static func interval(_ minutes: Int) -> String { minutes == 0 ? "Off" : minutes < 60 ? "\(minutes) min" : "\(minutes / 60) h" }

    /// Reads the settings again. What could not be read stays as it was.
    private func reread() async {
        guard let backend = store.monosBackend else { return }
        reads += 1
        let mine = reads, shown = box.catalog
        if let composer = store.composer {
            let fresh = ChatStore(box.ref)
            // Not over a choice made in the model sheet while this was on its way.
            if (try? await composer.loadCatalog(fresh)) != nil, mine == reads, box.catalog == shown { box.catalog = fresh.catalog }
        }
        if details != nil, let next = try? await backend.details(of: mono), mine == reads { details = next }
    }

    private func key(_ field: String) -> String { "mono/\(mono)/\(field)" }

    private func save(_ change: MonoChange) {
        store.updateMono(mono, [change], failed: "The Mono was not changed", applied: {
            // A read that began before this has the old value.
            reads += 1
            details = details?.applying(change)
        })
    }

    private func configure(_ change: SessionChange) {
        reads += 1
        store.configure(change, in: box) { store.monoChanges += 1 }
    }
}

/// The name and look of a Mono.
struct MonoNameSheet: View {
    let store: AppStore
    let mono: MonoSummary
    let close: () -> Void
    @State private var name: String
    @State private var look: MonoLook
    @FocusState private var typing: Bool

    init(store: AppStore, mono: MonoSummary, close: @escaping () -> Void) {
        self.store = store
        self.mono = mono
        self.close = close
        _name = State(initialValue: mono.name)
        _look = State(initialValue: mono.look)
    }

    var body: some View {
        SheetScaffold(title: "Name and look", done: "Save", canDone: !name.trimmingCharacters(in: .whitespaces).isEmpty, cancel: ("Cancel", close), onDone: save) {
            MonoLookPicker(name: $name, look: $look, focus: $typing)
        }
    }

    private func save() {
        let name = name.trimmingCharacters(in: .whitespaces)
        // The row this was opened from shows it, waiting.
        store.updateMono(mono.id, (name != mono.name ? [.name(name)] : []) + (look != mono.look ? [.look(look)] : []), failed: "The name and look were not saved")
        close()
    }
}
