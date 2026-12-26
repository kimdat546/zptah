import Foundation
import ZptahUI
import ZptahWire

/// Part 3.2 on the real link: what this phone sees of the computer.
extension LinkBackend: SelectionBackend {
    /// Adding needs a passkey ticket: the server's page gives it, and the computer takes it only from a phone with Control.
    var canWiden: Bool { model.handoff == true && model.canControl }
    var addsElsewhere: String {
        model.handoff == true
            ? "This phone is read only, so it can only take away here. On \(store.computer.name), open Settings, Devices, Web app to add more or to give this phone Control."
            : "This phone can only take away here. Add more on \(store.computer.name) under Settings, Devices, Web app."
    }
    var listsInSettings: Bool { true }

    func selection() async throws -> PhoneSelection {
        guard model.confirmed, model.desktopOnline else { throw BackendError("\(store.computer.name) cannot be reached now") }
        let json = try await model.request("device.selection", [:])
        return Wire.selection(json, workspace: model.lastWorkspaceJson.map(JSON.object) ?? [:])
    }

    func save(_ selection: PhoneSelection) async throws {
        var (params, widens) = Wire.change(selection)
        guard !params.isEmpty else { return }
        guard model.confirmed, model.desktopOnline else { throw BackendError("\(store.computer.name) cannot be reached now") }
        if widens {
            guard canWiden else { throw BackendError(addsElsewhere) }
            params["ticket"] = try await model.ticket(.widenSelection, on: desktopId)
        }
        _ = try await model.request("device.selection", params)
        await model.refreshWorkspace()
    }
}
