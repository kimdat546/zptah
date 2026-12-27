import SwiftUI

/// The usage limit of a chat with what can be done about it: resume, resume at reset, or another account. In the chat,
/// and on the page of a Mono that waits for it.
struct UsageLimitSection: View {
    let store: AppStore
    let chat: ChatStore
    let limit: UsageLimit

    private var canSend: Bool { store.computer.status == .online && store.computer.canControl }

    var body: some View {
        let others = chat.catalog.map { catalog in catalog.usableAccounts.filter { $0.id != catalog.account } } ?? []
        return VStack(alignment: .leading, spacing: 18) {
            UsageLimitCard(
                limit: limit, now: store.clock(), canSend: canSend,
                switchAccount: others.isEmpty || !canSend ? nil : { chat.sheet = .model }
            ) { atReset, enabled in
                guard let composer = store.composer else { return }
                store.perform(chat.key("resume"), failed: enabled ? "The chat was not resumed" : "The resume was not cancelled") {
                    do {
                        try await composer.resumeUsage(chat, atReset: atReset, enabled: enabled, wake: false)
                    } catch let refused as SendRefused where refused.code == "wake_required" {
                        chat.sheet = .wake(WakeRequest(action: .resume(atReset: atReset), instance: chat.cloudInstance ?? "Cloud instance", price: chat.cloudPrice))
                    }
                }
            }
            if !others.isEmpty, canSend {
                OtherAccounts(accounts: others, usage: chat.usage) { account in
                    store.configure(.account(account.id), in: chat)
                }
            }
        }
        .task {
            if chat.catalog == nil { try? await store.composer?.loadCatalog(chat) }
            try? await store.composer?.loadUsage(chat)
        }
    }
}
