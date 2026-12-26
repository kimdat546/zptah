import SwiftUI

/// The model, account and access rows of a Mono, in Edit Mono and in New Mono.
struct MonoModelRows: View {
    /// Whose changes the rows wait for; `nil` for a Mono that does not exist yet.
    var chat: ChatStore?
    let catalog: ModelCatalog
    let model: String
    /// No row without one.
    let account: String?
    let access: String
    let openModel: () -> Void
    let chooseAccess: (String) -> Void
    let chooseFullAccess: () -> Void

    var body: some View {
        button("Model", .sparkle, model, openModel).pending(chat?.key("runs") ?? "")
        if let account {
            RowDivider()
            button("Account", .account, account, openModel)
        }
        RowDivider()
        Menu {
            ForEach(catalog.accessModes.filter { $0.id != "full-access" }) { mode in
                Button { chooseAccess(mode.id) } label: {
                    if mode.id == access { Label(mode.label, systemImage: "checkmark") } else { Text(mode.label) }
                }
            }
            if access != "full-access" {
                Button("Full access…", action: chooseFullAccess)
            }
        } label: {
            ListRow(icon: .shield, title: "Access", value: access == "auto-accept-edits" ? "Auto-accept edits" : ModelCatalog.accessLabel(access))
        }
        .pending(chat?.key("access") ?? "")
    }

    private func button(_ title: String, _ icon: IconName, _ value: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { ListRow(icon: icon, title: title, value: value) }.buttonStyle(RowButtonStyle())
    }
}
