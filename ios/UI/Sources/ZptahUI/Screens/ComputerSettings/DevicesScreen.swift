import SwiftUI

/// S79: who may reach the computer. The computer decides; a phone can ask for less.
struct DevicesScreen: View {
    let store: AppStore
    @State private var list: DeviceList?
    @State private var problem: ReadProblem?
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let state = store.computerSettings
        let passkey = store.computerSettingsBackend?.canUsePasskeyForDevices == true
        Page(title: "Devices and access", subtitle: store.computer.name) {
            if let list {
                ForEach(list.devices.filter { $0.access == .waiting }) { pending($0, confirms: store.computerSettingsBackend?.canConfirmDevices == true) }
                let confirmed = list.devices.filter { $0.access != .waiting }
                if !confirmed.isEmpty {
                    SectionLabel(title: "Confirmed").padding(.top, list.devices.count > confirmed.count ? 18 : 0)
                    RowGroup(confirmed) { device in
                        ListRow(icon: icon(device), title: device.name, subtitle: used(device),
                                pill: device.access == .control ? ("Control", .success) : ("Read only", .neutral), trailing: .none)
                    }
                }
                if let own = confirmed.first(where: \.current) {
                    SectionLabel(title: "This phone").padding(.top, 18)
                    SettingsCard {
                        if own.requestedRead {
                            ListRow(icon: .lock, title: "Read only requested", subtitle: "This phone has Control until \(store.computer.name) applies it", trailing: .none)
                        } else if own.access == .control {
                            SettingsAction(icon: .lock, title: "Lower to read only", subtitle: "\(store.computer.name) applies it", trailing: .none) { state.sheet = .lower }
                        } else {
                            ListRow(icon: .lock, title: "Read only", subtitle: "Control is given on the computer", trailing: .none)
                        }
                        if let terminal = list.webTerminal {
                            RowDivider()
                            ListRow(icon: .terminal, title: "Allow web terminal", subtitle: "Changed on the computer", value: terminal ? "On" : "Off", trailing: .none)
                        }
                    }
                }
                let others = confirmed.filter { !$0.current }
                if passkey, !others.isEmpty {
                    SettingsCard {
                        ForEach(others) { device in
                            if device.id != others.first?.id { RowDivider() }
                            SettingsAction(icon: .trash, title: "Revoke \(device.name)", color: Tone.danger, trailing: .none) { state.sheet = .revoke(device) }
                        }
                    }
                    .padding(.top, 18)
                } else if !others.isEmpty {
                    FootNote("Take a device's access away on the computer or in the web app, with your passkey.").padding(.top, 12)
                }
            } else if let problem {
                ReadFailure(store: store, key: "read/devices", title: "Could not read the devices", problem: problem, read: read)
            } else {
                LoadingRows(count: 3, computer: store.computer.name)
            }
        }
        .computerSheets(store)
        .task(id: state.revision) {
            await read()
            // Read again until the grant itself says read only, for as long as other own actions are watched.
            let end = store.clock().addingTimeInterval(CloudAction.window)
            while list?.devices.contains(where: \.requestedRead) == true, store.clock() < end, !Task.isCancelled {
                try? await Task.sleep(for: store.cloud.pollEvery)
                await read()
            }
        }
    }

    private func pending(_ device: DeviceAccess, confirms: Bool) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            CardHead(name: device.name, pill: ("Wants access", .warning))
            Text("Confirm only if the fingerprint is the same on that device.").type(.labelRegular, Tone.soft)
            Text(device.fingerprint).type(.code).frame(maxWidth: .infinity, minHeight: 44)
                .background(Tone.background, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            // One under the other at the largest sizes, or "Confirm" is broken in the middle.
            let buttons = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 9)) : AnyLayout(HStackLayout(spacing: 9))
            buttons {
                Button("Deny") { store.computerChange("Denied") { try await $0.deny(device: device) } }
                    .buttonStyle(PillButtonStyle(variant: .secondary))
                if confirms {
                    Button("Confirm") { store.computerSettings.sheet = .confirm(device) }.buttonStyle(PillButtonStyle())
                }
            }
            .disabled(store.computerSettings.busy)
            if !confirms { Text("Confirm it on the computer.").type(.meta, Tone.muted) }
        }
        .padding(16)
        .background(Tone.surface, in: RoundedRectangle(cornerRadius: Metric.sheetRadius, style: .continuous))
    }

    private func icon(_ device: DeviceAccess) -> IconName {
        switch device.form {
        case .phone: .phone
        case .laptop: .laptop
        case .other: .device
        }
    }

    private func used(_ device: DeviceAccess) -> String? {
        if device.current { return "Used now" }
        return device.lastUsed.map { "Used \(Format.longAgo($0, now: store.clock()))" }
    }

    private func read() async {
        guard let backend = store.computerSettingsBackend else { return }
        do {
            let read = try await backend.devices()
            guard !Task.isCancelled else { return }
            list = read
            problem = nil
        } catch {
            guard !Task.isCancelled else { return }
            guard let failed = ReadProblem(error) else { return }
            // An access list that may be wrong is not shown.
            list = nil
            problem = failed
        }
    }
}
