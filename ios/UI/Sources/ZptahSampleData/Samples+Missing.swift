import Foundation
import ZptahUI

/// States no design screen draws: a page that still waits for the computer, or could not read it. What fails is said
/// with `-readsFail` and `-readsHang`.
extension SampleBackend {
    func showMissing(_ screen: String) -> Bool {
        let ref = Samples.storefront
        switch screen {
        // Nothing read yet, unlike s201.
        case "diff": store.path = [.changes(.diff(ref, path: "src/auth/session.ts"))]
        case "diffGone": store.path = [.changes(.diff(ref, path: "src/old.ts"))]
        case "changes": store.path = [.files(.project(ref, tab: .changes))]
        case "git": store.path = [.files(.project(ref, tab: .git))]
        case "inboxLoading", "inboxFailed", "inboxOffline", "sessionsFailed":
            store.monos = []
            store.sessions = []
            store.inbox = []
            store.loaded = false
            store.loadFailed = screen.hasSuffix("Failed")
            if screen == "inboxOffline" { store.computer.status = .offline }
            store.tab = screen == "sessionsFailed" ? .sessions : .inbox
        case "inboxSaved":
            store.inbox = []
            store.savedAt = Samples.ago(minutes: 4)
            store.computer.status = .offline
            store.tab = .inbox
        case "image": store.path = [.chat(Samples.pixel), .transcript(.image(FileRef(chat: Samples.pixel, path: "checkout.png", byline: "Made by Pixel")))]
        case "html": store.path = [.chat(Samples.atlas), .transcript(.html(FileRef(chat: Samples.atlas, path: "report.html", byline: "Made by Atlas")))]
        case "document": store.path = [.chat(Samples.pixel), .transcript(.document(DocumentRef(chat: Samples.pixel, documentId: "notes", title: "Release notes")))]
        case "devices": store.path = [.computerSettings(.devices)]
        case "update": store.path = [.computerSettings(.update)]
        case "defaultModel": store.path = [.computerSettings(.defaultModel)]
        case "computerSettings": store.path = [.computerSettings(.overview)]
        case "cloudSettings": store.path = [.cloud(.settings)]
        case "cloudDefaults": store.path = [.cloud(.projectDefaults(projectId: "infra"))]
        case "alertsBlocked": store.nextSteps = [.notificationsBlocked]
        case "stayBlocked", "settingsBlocked":
            store.settings.stayBlocked = true
            store.settings.notificationsBlocked = true
            store.tab = .settings
            if screen == "stayBlocked" { store.path = [.preferences(.connected)] }
        case "boardStale":
            store.monoBoards[Samples.pixel.id] = Samples.board
            store.path = [.monos(.tasks(mono: Samples.pixel.id))]
        case "readingPhoto":
            openChat(Samples.pixel) { chat in
                chat.items = Samples.shortChat(title: "Pixel")
                chat.draft = "What is wrong on this page?"
                Task { await chat.readFiles(1) { try? await Task.sleep(for: .seconds(3600)) } take: { _ in } }
            }
        case "monoSessions", "monoSessionsHome", "monoSessionsSearch":
            store.monoSessions = Samples.monoSessions
            if screen == "monoSessions" { store.tab = .sessions }
            if screen == "monoSessionsSearch" { store.searchDraft = "the"; store.path = [.computers(.search)] }
        // The first one comes to rest, then leaves the list, also while its chat is open.
        case "monoSessionEnds":
            store.monoSessions = Samples.monoSessions
            store.tab = .sessions
            Task {
                try? await Task.sleep(for: .seconds(8))
                store.monoSessions[0].status = .done
                try? await Task.sleep(for: .seconds(4))
                store.monoSessions.removeFirst()
            }
        case "computers": store.path = [.computers(.list)]
        case "switchComputer": store.sessionSheet = .switchComputer
        default: return false
        }
        return true
    }
}
