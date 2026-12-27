import Foundation
import ZptahUI
import ZptahWire

/// The vault over the real link. Revealing, removing and a changed value or site need a passkey ticket, which the server's
/// page gives as far as its owner turned that on; otherwise the pages say where to do it. A value only travels inside the
/// link that is encrypted to the computer: the page and the server get the entry's id. Nothing here logs or keeps a value.
extension LinkBackend: VaultBackend {
    var canChangeVault: Bool { model.offers(.vault) }
    var canRevealVault: Bool { model.offers(.vaultReveal) }

    func vaultEntries() async throws -> [VaultEntry] {
        Wire.vaultEntries(try await vaultCall("vault.list", [:], fallback: .unreadable))
    }

    func addVaultEntry(_ draft: VaultDraft) async throws {
        _ = try await vaultCall("vault.add", Wire.vaultAddParams(draft), fallback: .notSaved)
    }

    func updateVaultEntry(_ entry: VaultEntry, to draft: VaultDraft) async throws {
        var ticket: String?
        let generation = store.vault.generation
        if draft.needsPasskey(over: entry) {
            guard canChangeVault else { throw VaultError(.notConfirmed) }
            let site = draft.origin.trimmingCharacters(in: .whitespacesAndNewlines)
            let newSite = site != entry.origin
            ticket = try await vaultTicket(!newSite ? .vaultValue : draft.value.isEmpty ? .vaultSite : .vaultValueSite, entry,
                                           detail: newSite ? (site.isEmpty ? "No site" : site) : nil)
            // The app was left or the link was lost while the page was open: the typed value is gone, this copy with it.
            guard draft.value.isEmpty || generation == store.vault.generation else { throw VaultError(.cleared) }
        }
        guard let params = Wire.vaultUpdateParams(entry, draft, ticket: ticket) else { throw VaultError(.notConfirmed) }
        _ = try await vaultCall("vault.update", params, fallback: .notSaved)
    }

    func revealVaultEntry(_ entry: VaultEntry) async throws -> VaultSecret {
        guard canRevealVault else { throw VaultError(.notConfirmed) }
        let generation = store.vault.generation
        let ticket = try await vaultTicket(.vaultReveal, entry)
        // Nobody waits for the value any more, so the computer is not asked for it.
        guard generation == store.vault.generation else { throw CancellationError() }
        let reply = try await vaultCall("vault.reveal", ["name": entry.id, "ticket": ticket], fallback: .unreadable, lost: .offline)
        guard let value = reply["value"] as? String else { throw VaultError(.unreadable) }
        return VaultSecret(value)
    }

    func removeVaultEntry(_ entry: VaultEntry) async throws {
        guard canChangeVault else { throw VaultError(.notConfirmed) }
        let ticket = try await vaultTicket(.vaultRemove, entry)
        do {
            _ = try await vaultCall("vault.remove", ["name": entry.id, "ticket": ticket], fallback: .notDeleted, lost: .maybeDeleted)
        } catch let error as VaultError {
            // These were refused before anything was done, or never sent.
            if [.notConfirmed, .rateLimited, .lostControl, .updateNeeded, .offline, .gone].contains(error.failure) { throw error }
            // Never sent again by itself: the list says what happened, as far as it can be read. After a lost answer the
            // computer may still be at it, so an entry that is still there proves nothing.
            guard let left = try? await vaultEntries() else { throw VaultError(.maybeDeleted) }
            if left.contains(where: { $0.id == entry.id }) { throw error }
            // Gone: an entry of this name made later is removed by a new command.
            model.forgetCommand("vault.remove", ["name": entry.id])
        }
    }

    /// The passkey, for this step on this entry. A failure here means that the computer was not asked.
    private func vaultTicket(_ action: HandoffAction, _ entry: VaultEntry, detail: String? = nil) async throws -> String {
        do {
            return try await model.ticket(action, on: desktopId, detail: detail, entry: (entry.id, entry.name))
        } catch let refused as SendRefused where refused.code == "cancelled" {
            throw VaultError(.passkeyCancelled)
        } catch let error as APIError where error.code == "rate_limited" {
            throw VaultError(.rateLimited)
        } catch let error as CancellationError {
            throw error
        } catch {
            throw VaultError(.notConfirmed)
        }
    }

    /// A refusal becomes one of the app's own words. A call that was never sent reads as offline; a change whose answer
    /// was lost may have arrived. The computer's text is only matched.
    private func vaultCall(_ method: String, _ params: [String: Any], fallback: VaultFailure, lost: VaultFailure = .maybeSaved) async throws -> [String: Any] {
        guard model.currentDesktop?.id == desktopId else { throw CancellationError() }
        do {
            return try await model.request(method, params)
        } catch LinkError.Desktop(let message, let code, _) where code == "timeout" || CommandIds.isNotAnswered(message, code: code) || message == "Desktop is unavailable" {
            // The last one can also come after the computer took the call.
            throw VaultError(method == "vault.list" ? .offline : lost)
        } catch LinkError.Desktop(let message, let code, _) {
            throw VaultError(.from(code: code ?? "", message: message, fallback: fallback))
        } catch LinkError.SessionEnded {
            throw VaultError(method == "vault.list" ? .offline : lost)
        } catch {
            throw VaultError(.offline)
        }
    }
}
