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
