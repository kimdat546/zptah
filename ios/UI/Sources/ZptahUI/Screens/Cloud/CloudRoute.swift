import SwiftUI

/// The pages of part 4.6 cloud. Add the page to `CloudDestination`; nothing outside this folder changes.
public enum CloudRoute: Hashable, Sendable {
    case instances
    case settings
    case projectDefaults(projectId: String)
}

struct CloudDestination: View {
    let store: AppStore
    let route: CloudRoute

    var body: some View {
        switch route {
        case .instances: if let gap = store.cloudGap { CloudGapScreen(store: store, gap: gap) } else { CloudInstancesScreen(store: store) }
        case .settings: CloudSettingsScreen(store: store)
        case .projectDefaults(let id): CloudDefaultsScreen(store: store, projectId: id)
        }
    }
}

/// In place of the instances while the computer cannot be asked for them. The list takes its place by itself once it can.
struct CloudGapScreen: View {
    let store: AppStore
    let gap: AppStore.CloudGap

    var body: some View {
        Page(title: "Cloud", subtitle: store.computer.name) {
            Group {
                switch gap {
                case .waiting: LoadingRows(computer: store.computer.name)
                case .offline:
                    EmptyState(icon: .cloudOff, title: store.computer.status == .noRelay ? "No connection" : "\(store.computer.name) is offline",
                               message: "The cloud instances are read from \(store.computer.name). Running ones go on, and can cost money.")
                        .padding(.top, 60)
                    WideButton(label: "Try again", icon: .refresh, variant: .secondary) { store.wait("read/workspace") { await store.backend?.refresh() } }
                        .padding(.top, 28)
                case .notOffered:
                    EmptyState(icon: .cloudOff, title: "No cloud on this computer", message: "This version of zptah on \(store.computer.name) does not show its cloud to a phone. Update it there.")
                        .padding(.top, 60)
                }
            }
            .frame(maxWidth: .infinity)
        }
    }
}
