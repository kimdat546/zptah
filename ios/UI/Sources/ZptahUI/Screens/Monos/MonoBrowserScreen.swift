import SwiftUI

/// S50: what a Mono may do in the browser. Only what the computer lets a phone change is offered: where no passkey can be
/// asked for, that is taking something away.
struct MonoBrowserScreen: View {
    let store: AppStore
    let mono: String
    @State private var browser: MonoBrowser?
    @State private var reload = 0
    @State private var sites: Sites?
    @State private var turningOff = false
    @State private var warning = false
    /// The default profile that was unticked, until the one to take its place is chosen.
    @State private var removing: String?

    enum Sites: String, Identifiable { case blocked, allowed; var id: String { rawValue } }

    var body: some View {
        Page(title: "Browser", subtitle: store.mono(mono)?.name) {
            Loading(store: store, key: reload, load: { try await $0.browser(of: mono) }, value: $browser) { browser in content(browser) }
        }
        .bottomSheet(item: $sites, height: { _ in 520 }) { sites in sitesSheet(sites) }
        .bottomSheet(isPresented: $warning, height: 480) { fullAutoSheet }
        .confirmationDialog("Turn the browser off?", isPresented: $turningOff, titleVisibility: .visible) {
            Button("Turn off", role: .destructive) { apply(.enabled(false)) }
        } message: {
            Text("Turning it on again needs your passkey, on \(store.computer.name).")
        }
    }

    /// Why nothing can be raised from here; `nil` when it can.
    private var elsewhere: String? {
        guard let backend = store.monosBackend else { return "Change it on \(store.computer.name)." }
        if let elsewhere = backend.browserElsewhere { return elsewhere }
        return browser?.setupAllowed == false ? "\(store.computer.name) does not take this from a phone. Change it there." : nil
    }
    private var passkey: Bool { elsewhere == nil }

    private func allowed(_ change: MonoBrowserChange, _ browser: MonoBrowser) -> Bool {
        store.canAnswerNow && (passkey || !change.raises(browser))
    }

    private var key: String { "mono/\(mono)/browser" }

    private func content(_ known: MonoBrowser) -> some View {
        // The sites stay as they are until the change is made; the rest shows what was chosen.
        let browser = store.changes.choice(key, as: MonoBrowserChange.self).map { known.applying($0) } ?? known
        return VStack(alignment: .leading, spacing: 0) {
            Card {
                if allowed(.enabled(!browser.enabled), browser) {
                    SwitchRow(icon: .globe, title: "Use the browser", isOn: Binding(get: { browser.enabled }, set: { on in
                        if !on, !passkey { turningOff = true } else { apply(.enabled(on)) }
                    }))
                } else {
                    ListRow(icon: .globe, title: "Use the browser", value: browser.enabled ? "On" : "Off", trailing: .none)
                }
                if browser.allowedProfileIds == nil {
                    RowDivider()
                    if allowed(.profile(""), browser), browser.profiles.count > 0 {
                        Menu {
                            ForEach(browser.profiles) { profile in Button(profile.name) { apply(.profile(profile.id)) } }
                        } label: {
                            ListRow(icon: .account, title: "Browser profile", value: browser.profileName)
                        }
                        .environment(\.isPending, browser.profileId != known.profileId)
                    } else {
                        ListRow(icon: .account, title: "Browser profile", value: browser.profileName.isEmpty ? "None" : browser.profileName, trailing: .none)
                    }
                }
            }
            if let ticked = browser.allowedProfileIds { profiles(browser, ticked: ticked, known: known) }
            SectionLabel(title: "Trust level").padding(.top, 18)
            RowGroup(BrowserTrust.allCases, id: \.self) { trust in
                let row = ListRow(icon: trust == .readOnly ? .eye : trust == .act ? .shield : .bolt, title: trust.label, subtitle: trust.note, trailing: trust == browser.trust ? .check(true) : .none)
                if trust != browser.trust, allowed(.trust(trust), browser) {
                    Button { if trust == .fullAuto { warning = true } else { apply(.trust(trust)) } } label: { row }.buttonStyle(RowButtonStyle())
                } else {
                    row.environment(\.isPending, trust == browser.trust && trust != known.trust)
                        .opacity(trust == browser.trust || passkey || trust < browser.trust ? 1 : 0.5)
                }
            }
            FootNote(elsewhere ?? "Turning the browser on or allowing more asks for your passkey. Each change is shown on \(store.computer.name).")
                .padding(.top, 18)
            SectionLabel(title: "Sites").padding(.top, 16)
            Card {
                Button { sites = .blocked } label: { ListRow(icon: .cancelCircle, title: "Blocked sites", value: "\(known.blocked.count)") }
                    .buttonStyle(RowButtonStyle())
                RowDivider()
                Button { sites = .allowed } label: { ListRow(icon: .check, title: "Only these sites", value: known.allowed.isEmpty ? "Any site" : "\(known.allowed.count)") }
                    .buttonStyle(RowButtonStyle())
            }
            if !browser.activity.isEmpty {
                SectionLabel(title: "Recent activity").padding(.top, 18)
                RowGroup(Array(browser.activity.enumerated()), id: \.offset) { _, step in
                    ListRow(icon: IconName(rawValue: step.icon) ?? .file, title: step.text, value: step.time, trailing: .none)
                }
            }
        }
    }

    /// The profiles of a computer that lets a Mono use several: tick them, one is the default.
    @ViewBuilder private func profiles(_ browser: MonoBrowser, ticked: [String], known: MonoBrowser) -> some View {
        SectionLabel(title: "Browser profiles").padding(.top, 18)
        if browser.profiles.isEmpty {
            Banner(icon: .computer, title: "No browser profile yet", subtitle: "\(store.computer.name) knows no Ardia profile yet. Open Ardia there, then come back.", style: .warning)
                .padding(.bottom, ticked.isEmpty ? 0 : 10)
        }
        let rows = browser.profiles.map(\.id) + browser.missingProfileIds
        if !rows.isEmpty {
            RowGroup(rows, id: \.self) { id in profileRow(id, browser, ticked: ticked, known: known) }
                .confirmationDialog("Take off the default profile?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), titleVisibility: .visible, presenting: removing) { id in
                    ForEach(self.browser?.otherDefaults ?? []) { other in
                        Button("Use \(other.name) instead") { apply(.removeProfile(id, newDefault: other.id)) }
                    }
                } message: { id in
                    Text("\(known.profileName(of: id)) is the default. Choose the profile that takes its place. This asks for your passkey.")
                }
        }
        FootNote("The Mono uses only the ticked profiles and starts with the default one. At least one stays ticked.")
            .padding(.top, 10)
    }

    @ViewBuilder private func profileRow(_ id: String, _ browser: MonoBrowser, ticked: [String], known: MonoBrowser) -> some View {
        let on = ticked.contains(id)
        let isDefault = id == browser.profileId
        let missing = browser.missingProfileIds.contains(id)
        let name = browser.profileName(of: id)
        // The computer takes no empty list, and a default only passes to a ticked profile that is still there.
        let toggle: MonoBrowserChange? = !on ? .allowProfile(id)
            : ticked.count == 1 || (isDefault && browser.otherDefaults.isEmpty) ? nil
            : .removeProfile(id, newDefault: isDefault ? browser.otherDefaults.first?.id : nil)
        let usable = toggle.map { allowed($0, browser) } ?? false
        let waiting = on != (known.allowedProfileIds?.contains(id) == true) || (isDefault && browser.profileId != known.profileId)
        let note: String? = !missing ? nil
            : on && ticked.count == 1 ? "\(id) is not on \(store.computer.name) any more. Tick another profile to remove it." : "\(id) is not on \(store.computer.name) any more"
        let row = ListRow(icon: missing ? .warning : .account, title: name, subtitle: note, value: isDefault ? "Default" : nil,
                          iconColor: missing ? Tone.warning : Tone.text, trailing: .check(on))
        VStack(alignment: .leading, spacing: 0) {
            if !missing, usable, let toggle {
                Button { if isDefault { removing = id } else { apply(toggle) } } label: { row }
                    .buttonStyle(RowButtonStyle())
                    .accessibilityHint(on ? "Takes it off this Mono" : "Lets this Mono use it")
                    .accessibilityIdentifier("profile/\(id)")
            } else {
                row.opacity(on || passkey ? 1 : 0.5)
                    .accessibilityIdentifier("profile/\(id)")
            }
            if missing, usable, let toggle {
                profileAction("Remove", label: "Remove \(name) \(id)") { if isDefault { removing = id } else { apply(toggle) } }
            } else if !missing, on, !isDefault, allowed(.profile(id), browser) {
                profileAction("Make default", label: "Make \(name) the default") { apply(.profile(id)) }
            }
        }
        .environment(\.isPending, waiting)
    }

    private func profileAction(_ title: String, label: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Text(title).type(.label, Tone.accent)
                .frame(maxWidth: .infinity, minHeight: Metric.touch, alignment: .leading)
                // Under the name of its row.
                .padding(.leading, 54)
        }
        .buttonStyle(RowButtonStyle())
        .accessibilityLabel(label)
    }

    private func sitesSheet(_ kind: Sites) -> some View {
        SitesSheet(
            title: kind == .blocked ? "Blocked sites" : "Only these sites",
            sites: kind == .blocked ? browser?.blocked ?? [] : browser?.allowed ?? [],
            note: kind == .blocked
                ? (passkey ? "The Mono never opens these. Unblocking one asks for your passkey." : "The Mono never opens these. Unblocking one needs your passkey, on \(store.computer.name).")
                : (browser?.allowed.isEmpty != false ? "Any site may be opened. Adding one here limits the Mono to it." : "The Mono opens only these."),
            canRemove: { site in browser.map { allowed(kind == .blocked ? .unblock(site) : .disallow(site), $0) } ?? false },
            remove: { apply(kind == .blocked ? .unblock($0) : .disallow($0)) },
            add: browser.flatMap { allowed(kind == .blocked ? .block("") : .allow(""), $0) ? { apply(kind == .blocked ? .block($0) : .allow($0)) } : nil },
            close: { sites = nil }
        )
    }

    private var fullAutoSheet: some View {
        ConfirmSheet(icon: .warning, color: Tone.warning, fill: Tone.warningFill, title: "Turn on Full auto?",
                     message: browser.map(\.fullAutoWarning).flatMap { $0.isEmpty ? nil : $0 } ?? "\(store.mono(mono)?.name ?? "The Mono") acts in the browser without asking first. Payments and banking still ask.",
                     messageAlignment: .leading) {
            EmptyView()
        } buttons: {
            Button { warning = false; apply(.trust(.fullAuto)) } label: { Label { Text("Turn on Full auto") } icon: { Icon(.fingerprint, size: 18) } }
                .buttonStyle(PillButtonStyle(variant: .warning, height: 50))
                .disabled(!store.canAnswerNow)
            Button("Cancel") { warning = false }.buttonStyle(PillButtonStyle(variant: .secondary, height: 50))
        }
    }

    private func apply(_ change: MonoBrowserChange) {
        guard let current = browser, allowed(change, current) else { return }
        // The server's page opens over the app, not over a sheet of it.
        if change.raises(current) { sites = nil }
        store.monoChange(key, choice: change, failed: "The browser settings were not changed", check: { backend in
            let now = try await backend.browser(of: mono)
            browser = now
            return now.has(change)
        }) { backend in
            do { browser = try await backend.change(change, browserOf: mono) } catch let refused as SendRefused where refused.code == "changed" {
                // What it says to look at.
                if let now = try? await backend.browser(of: mono) { browser = now }
                throw refused
            }
        }
    }
}

private struct SitesSheet: View {
    let title: String
    let sites: [String]
    let note: String
    let canRemove: (String) -> Bool
    let remove: (String) -> Void
    let add: ((String) -> Void)?
    let close: () -> Void
    @State private var text = ""

    var body: some View {
        SheetScaffold(title: title, onDone: close) {
            VStack(alignment: .leading, spacing: 14) {
                if !sites.isEmpty {
                    RowGroup(sites, id: \.self) { site in
                        HStack(spacing: 14) {
                            Icon(.globe)
                            Text(site).type(.row).lineLimit(1).truncationMode(.middle).frame(maxWidth: .infinity, alignment: .leading)
                            if canRemove(site) {
                                Button { remove(site) } label: { Icon(.close, size: 18).foregroundStyle(Tone.muted).frame(width: Metric.touch, height: Metric.touch) }
                                    .buttonStyle(PressableStyle())
                                    .accessibilityLabel("Remove \(site)")
                            }
                        }
                        .padding(.leading, 16)
                        .padding(.trailing, 4)
                        .frame(minHeight: 54)
                    }
                }
                if let add {
                    HStack(spacing: 10) {
                        TextField("example.com", text: $text, prompt: fieldPrompt("example.com"))
                            .type(.body)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.URL)
                            .padding(.horizontal, 16)
                            .frame(minHeight: 50)
                            .background(Tone.surface, in: RoundedRectangle(cornerRadius: Metric.wellRadius, style: .continuous))
                        Button("Add") {
                            add(text.trimmingCharacters(in: .whitespaces))
                            text = ""
                        }
                        .buttonStyle(PillButtonStyle(height: 50, fillsWidth: false))
                        .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
                FootNote(note)
            }
        }
    }
}
