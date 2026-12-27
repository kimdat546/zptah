import SwiftUI

/// The name, mascot and colour of a Mono, as S41 lays them out.
struct MonoLookPicker: View {
    @Binding var name: String
    @Binding var look: MonoLook
    var focus: FocusState<Bool>.Binding

    private static let colors: [(Color, String)] = [
        (MonoLook.blue, "Blue"), (MonoLook.red, "Red"), (MonoLook.yellow, "Yellow"), (MonoLook.green, "Green"), (MonoLook.pink, "Pink"),
        (MonoLook.purple, "Purple"), (MonoLook.teal, "Teal"), (MonoLook.orange, "Orange"), (MonoLook.violet, "Violet"),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Name").type(.metaMedium, Tone.soft)
            TextField("Name your Mono", text: $name, prompt: fieldPrompt("Name your Mono"))
                .type(.body)
                .submitLabel(.done)
                .focused(focus)
                .padding(.horizontal, 16)
                .frame(minHeight: 50)
                .background(Tone.surface, in: RoundedRectangle(cornerRadius: Metric.wellRadius, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Metric.wellRadius, style: .continuous).strokeBorder(focus.wrappedValue ? Tone.accent : Tone.border, lineWidth: 1))
                .padding(.top, 7)
            if let tooLong = MonoName.tooLong(name) {
                Text(tooLong).type(.meta, Tone.danger).padding(.top, 7).padding(.horizontal, 4)
            }
            Text("Look").type(.metaMedium, Tone.muted).padding(.horizontal, 4).padding(.top, 14)
            VStack(spacing: 14) {
                ScrollViewReader { proxy in
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 4) {
                            ForEach(Mascot.allCases, id: \.self) { mascot in
                                let selected = mascot == look.mascot
                                Button { look.mascot = mascot } label: {
                                    PixelMono(MonoLook(mascot, look.color), size: 36)
                                        .frame(width: 44, height: 44)
                                        .background(selected ? Tone.raised : .clear, in: RoundedRectangle(cornerRadius: Metric.wellRadius, style: .continuous))
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(PressableStyle())
                                .accessibilityLabel(mascot.rawValue)
                                .accessibilityAddTraits(selected ? .isSelected : [])
                                .id(mascot)
                            }
                        }
                        .padding(.horizontal, 10)
                    }
                    .onAppear { proxy.scrollTo(look.mascot) }
                }
                // The slots are 44 points: a drawing that grew further with the text would run into its neighbours.
                .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                HStack(spacing: 0) {
                    ForEach(Self.colors, id: \.1) { color, label in
                        let selected = color == look.color
                        Button { look.color = color } label: {
                            Circle().fill(color)
                                .frame(width: 28, height: 28)
                                .overlay { if selected { Circle().strokeBorder(Tone.text, lineWidth: 1.5).frame(width: 36, height: 36) } }
                                .frame(maxWidth: .infinity, minHeight: 36)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(PressableStyle())
                        .accessibilityLabel(label)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
                .padding(.horizontal, 11)
            }
            .padding(.top, 10)
            .padding(.bottom, 12)
            .background(Tone.surface, in: RoundedRectangle(cornerRadius: Metric.groupRadius, style: .continuous))
            .padding(.top, 8)
        }
    }
}

/// S41 New Mono.
struct MonoCreateScreen: View {
    let store: AppStore
    @State private var name = ""
    @State private var look = MonoLook(.dino, MonoLook.violet)
    @State private var chosen: Set<String> = []
    @State private var usesBrowser = false
    @State private var creating = false
    @State private var failure: String?
    @State private var draft: NewMonoDraft?
    @State private var noSettings: String?
    @State private var sheet: Choosing?
    /// What the model sheet reads; the draft holds the choices.
    @State private var box = ChatStore(ChatRef(.mono, id: "new", title: "New Mono"))
    @FocusState private var typing: Bool

    private enum Choosing: String, Identifiable { case model, fullAccess; var id: String { rawValue } }

    var body: some View {
        let offersBrowser = store.monosBackend.map { $0.browserElsewhere == nil } == true
        Page(title: "New Mono") {
            PixelMono(look, size: 80)
                .frame(width: 120, height: 120)
                .background(Tone.surface, in: RoundedRectangle(cornerRadius: 36, style: .continuous))
                .frame(maxWidth: .infinity)
                .padding(.top, 2)
            MonoLookPicker(name: $name, look: $look, focus: $typing).padding(.top, 18)
            settings.padding(.top, 14)
            Text("Projects it works in").type(.metaMedium, Tone.muted).padding(.horizontal, 4).padding(.top, 14)
            if store.projectList.isEmpty {
                FootNote("This phone sees no projects, so the Mono starts without one.").padding(.top, 8).padding(.horizontal, 4)
            } else {
                RowGroup(store.projectList) { project in
                    let on = chosen.contains(project.id)
                    Button { if on { chosen.remove(project.id) } else { chosen.insert(project.id) } } label: {
                        ListRow(icon: .folder, title: project.name, trailing: .check(on))
                    }
                    .buttonStyle(RowButtonStyle())
                }
                .padding(.top, 8)
            }
            if offersBrowser {
                Card { SwitchRow(icon: .globe, title: "Use the browser", subtitle: "Choose a profile after you create it", isOn: $usesBrowser) }
                    .padding(.top, 18)
            }
            if let failure {
                Banner(icon: .warning, title: "Could not create the Mono", subtitle: failure, style: .danger).padding(.top, 14)
            }
        } footer: {
            Button("Create Mono", action: create)
                .buttonStyle(PillButtonStyle(height: 50))
                .disabled(creating || !MonoName.canSave(name) || !store.canAnswerNow)
                .padding(.horizontal, Metric.margin)
                .padding(.bottom, 0)
        }
        .onAppear {
            if chosen.isEmpty, let first = store.projectList.first { chosen = [first.id] }
            if let draft = store.monoDraftName { name = draft }
        }
        .task(id: store.canAnswerNow) { await load() }
        .bottomSheet(item: $sheet, height: { $0 == .model ? 772 : 520 }) { choosing in
            switch choosing {
            case .model: ModelSheet(store: store, chat: box, draft: choose) { sheet = nil }
            case .fullAccess:
                FullAccessConfirm(store: store, name: trimmed.isEmpty ? "This Mono" : trimmed, title: "Use Full access") {
                    choose(.access("full-access"))
                    sheet = nil
                } close: {
                    sheet = nil
                }
            }
        }
    }

    private var trimmed: String { MonoName.trimmed(name) }

    @ViewBuilder private var settings: some View {
        if let draft {
            let catalog = draft.catalog
            let computerDefault = "Computer default"
            Card {
                MonoModelRows(catalog: catalog, model: draft.hasModel ? catalog.modelLabel : computerDefault,
                              account: draft.hasModel ? catalog.accountLabel : computerDefault, access: catalog.access,
                              openModel: { sheet = .model }, chooseAccess: { choose(.access($0)) }, chooseFullAccess: { sheet = .fullAccess })
            }
            if !draft.hasModel { FootNote("Choose a model to choose its effort and account.").padding(.top, 8).padding(.horizontal, 4) }
            if catalog.access == "full-access" {
                FootNote("Your passkey is asked after the Mono is made.").padding(.top, 8).padding(.horizontal, 4)
            }
        } else if let noSettings {
            FootNote("The model and access could not be read: \(noSettings) The Mono gets the computer's own; change them in Edit Mono.")
                .padding(.horizontal, 4)
        }
    }

    private func load() async {
        guard draft == nil, store.canAnswerNow, let backend = store.monosBackend else { return }
        do {
            let loaded = NewMonoDraft(try await backend.newMonoOptions())
            draft = loaded
            box.catalog = loaded.catalog
            noSettings = nil
        } catch {
            noSettings = error.localizedDescription
        }
    }

    private func choose(_ change: SessionChange) {
        draft?.apply(change)
        box.catalog = draft?.catalog
    }

    private func create() {
        guard let backend = store.monosBackend, !creating else { return }
        let projects = store.projectList.map(\.id).filter(chosen.contains)
        let setup = draft?.setup ?? MonoSetup()
        let name = trimmed
        creating = true
        failure = nil
        store.wait("mono/create") {
            defer { creating = false }
            do {
                let made = try await backend.createMono(name: name, look: look, projects: projects, setup: setup)
                // The Mono exists from here on: whatever else fails is said, and nothing makes another.
                var problems = [made.unsaved].compactMap { $0 }
                var done: String?
                if setup.wantsFullAccess {
                    do {
                        try await backend.turnOnFullAccess(mono: made.chat.id)
                        done = "Full access is on"
                    } catch {
                        problems.append("Full access was not confirmed, so check Access in Edit Mono: \(error.localizedDescription)")
                    }
                    store.monoChanges += 1
                }
                if !problems.isEmpty { store.toast = problems.joined(separator: " ") } else if let done { store.succeeded = done; store.toast = done }
                store.path.removeAll { $0 == .monos(.create) }
                store.open(made.chat)
                if usesBrowser { store.path.append(.monos(.createBrowser(mono: made.chat.id))) }
            } catch {
                failure = error.localizedDescription
            }
        }
    }
}

/// S167: the browser of a Mono just made. Turning it on takes a passkey.
struct MonoCreateBrowserScreen: View {
    let store: AppStore
    let mono: String
    @State private var browser: MonoBrowser?
    @State private var profile: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let summary = store.mono(mono)
        let name = summary?.name ?? "Mono"
        Page(title: "New Mono", subtitle: name) {
            if let summary { PixelMono(summary.look, size: 72).frame(maxWidth: .infinity).padding(.top, 4) }
            Text("Let \(name) use the browser").type(.title).frame(maxWidth: .infinity).multilineTextAlignment(.center).padding(.top, 16)
                .accessibilityAddTraits(.isHeader)
            Text("Use a profile kept for this Mono, without your personal or work accounts.").type(.body, Tone.soft)
                .frame(maxWidth: 320).frame(maxWidth: .infinity).multilineTextAlignment(.center).padding(.top, 8)
            Loading(store: store, load: { try await $0.browser(of: mono) }, value: $browser) { browser in
                SectionLabel(title: "Browser profile").padding(.top, 20)
                if browser.profiles.isEmpty {
                    Banner(icon: .computer, title: "No browser profile yet", subtitle: "Open Ardia on the computer first.", style: .warning)
                } else {
                    RowGroup(browser.profiles) { item in
                        Button { profile = item.id } label: {
                            ListRow(icon: .globe, title: item.name, subtitle: item.note, trailing: .check(item.id == (profile ?? browser.profiles.first?.id)))
                        }
                        .buttonStyle(RowButtonStyle())
                    }
                    if store.showsStateGallery {
                        SectionLabel(title: "When there is none").padding(.top, 18)
                        Banner(icon: .computer, title: "No browser profile yet", subtitle: "Open Ardia on the computer first.", style: .warning)
                    }
                }
            }
        } footer: {
            VStack(spacing: 10) {
                if let elsewhere {
                    FootNote(elsewhere)
                } else {
                    Button(action: turnOn) { Label { Text("Turn on with passkey") } icon: { Icon(.fingerprint, size: 18) } }
                        .buttonStyle(PillButtonStyle(height: 50))
                        .disabled(browser?.profiles.isEmpty != false || !store.canAnswerNow)
                }
                Button("Not now") { dismiss() }.buttonStyle(PillButtonStyle(variant: .secondary, height: 50))
            }
            .padding(.horizontal, Metric.margin)
        }
    }

    private var elsewhere: String? {
        guard let backend = store.monosBackend else { return "Turn it on at \(store.computer.name)." }
        return backend.browserElsewhere ?? (browser?.setupAllowed == false ? "\(store.computer.name) does not take this from a phone. Turn it on there." : nil)
    }

    private func turnOn() {
        guard let chosen = profile ?? browser?.profiles.first?.id else { return }
        store.monoChange("mono/\(mono)/browser", doing: "Turning on the browser", done: "Browser is on", failed: "The browser was not turned on", check: { try await $0.browser(of: mono).has(.turnOn(profile: chosen)) }) { backend in
            _ = try await backend.change(.turnOn(profile: chosen), browserOf: mono)
        }
        dismiss()
    }
}
