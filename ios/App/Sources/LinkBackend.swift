import Combine
import SwiftUI
import UserNotifications
import ZptahShared
import ZptahUI
import ZptahWire

/// The real `Backend`: passes what the link delivers (through `AppModel` and `ChatModel`) to the screens, and their
/// actions to the computer. Nothing here decides what may be allowed; see `ApprovalPolicy` and the core.
@MainActor
final class LinkBackend: Backend {
    let store: AppStore
    let model: AppModel
    /// One open chat: its watch, and the earlier turns paged in above it.
    final class OpenChat {
        let link: ChatModel
        var updates: AnyCancellable?
        /// The last list of approvals that was shown.
        var approvalList = 0
        /// The last error of the watch that was shown.
        var watchError: String?
        weak var store: ChatStore?
        /// A Mono's browser cards, read every few seconds while it is open.
        var cards: [BrowserApproval] = []
        var cardPoll: Task<Void, Never>?
        /// The rows are being read; `again` when something changed since.
        var reading = false
        var again = false
        /// Counts the reads of the rows, and the last one shown: one that is overtaken is dropped.
        var asked = 0
        var shown = 0

        init(_ link: ChatModel) { self.link = link }
    }
    /// Sessions asked to come back from the cloud, until they are off it.
    var returning: Set<String> = []
    /// Sessions asked to move to the cloud, until they are on it.
    var leaving: Set<String> = []
    /// The turns a Mono's chat had right before it was asked to be reset.
    var beforeReset: [String: Set<String>] = [:]
    /// Monos this phone knows are deleted: the computer's list can still have them for a moment.
    var deletedMonos: Set<String> = []
    /// The computer this one shows; events of another one are not for it.
    let desktopId: String?
    let id = UUID()
    /// By the id of the `ChatStore`.
    private(set) var chats: [UUID: OpenChat] = [:]
    /// The Chief's machines were asked for before the link was confirmed.
    var machinesMissed = false
    private var updates: Set<AnyCancellable> = []

    /// Where the app was before it was ended, until it is there again.
    private var lastPlace: AppStore.Place?

    init(model: AppModel) {
        self.model = model
        desktopId = model.currentDesktop?.id
        store = AppStore(computer: Computer(name: model.currentDesktop?.name ?? "Computer", status: .reconnecting, canControl: false))
        store.backend = self
        if let desktopId {
            store.shelf = model.shelf(desktopId)
            store.sentFiles = SentFilesOfComputer(.app, computer: desktopId)
            lastPlace = model.takeLastPlace(desktopId)
        }
        // `objectWillChange` fires before the change; one hop later the values are the new ones.
        model.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.sync() } }
            .store(in: &updates)
        model.accountData.onClear("vault") { [weak store] in store?.vault.wipe() }
        model.accountData.onClear("computer settings") { [weak store] in
            store?.computerSettings.wipe()
            store?.terminal.wipe()
            store?.cloud.wipe()
        }
        model.$linkStatus
            .map { if case .confirmed = $0 { true } else { false } }
            .removeDuplicates()
            .filter { $0 }
            // The model has the new status one hop later.
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.linkConfirmed() } }
            .store(in: &updates)
        sync()
        offerNotifications()
    }

    /// The computer is not shown any more: everything stops, and nothing keeps this object or its store.
    func close() {
        updates = []
        for id in Array(chats.keys) { close(id) }
        // Another computer, a sign-out or a stopped link: nothing of the old vault stays.
        store.vault.wipe()
        ShareFile.clear()
        store.backend = nil
    }

    /// For who said "Not now" at first run: one row on Home until iOS has been asked.
    private func offerNotifications() {
        store.turnOnNotifications = { [weak self] in
            Task {
                guard let self else { return }
                await self.model.askForNotifications()
                self.store.nextSteps = self.model.notificationsJustDenied ? [.notificationsBlocked] : []
            }
        }
        Task { [weak self] in
            await self?.model.readNotificationAccess()
            if await UNUserNotificationCenter.current().notificationSettings().authorizationStatus == .notDetermined {
                self?.store.nextSteps = [.notifications]
            } else if self?.model.notificationsJustDenied == true {
                self?.store.nextSteps = [.notificationsBlocked]
            }
        }
    }

    /// What an open page could not read before the link was confirmed is read now, not at its next turn or never.
    private func linkConfirmed() {
        guard model.currentDesktop?.id == desktopId else { return }
        for open in chats.values {
            guard let chat = open.store else { continue }
            if chat.ref.kind == .mono {
                open.cardPoll?.cancel()
                pollCards(chat, open)
            }
            if chat.catalog == nil { Task { [weak self, weak chat] in if let chat { try? await self?.loadCatalog(chat) } } }
        }
        if machinesMissed {
            machinesMissed = false
            Task { [weak self] in await self?.loadComputers() }
        }
    }

    private var shownWorkspace: String?
    /// The computer has the capability `monoSessions`.
    private(set) var offersMonoSessions = false
    /// The sessions of Monos in the list, and the others. A list without the others says nothing new about them.
    private var listedMonoSessions: [SessionSummary] = []
    private var hiddenMonoSessions: [SessionSummary] = []
    /// Archived or deleted from here: not kept when the list drops them.
    var gone: Set<String> = []
    /// The older pages being read again, and those to read again after the page on its way.
    var rereads: [String: Task<Void, Never>] = [:]
    var rereadDue: Set<String> = []
    /// Goes up when the pages of a project are dropped: a page asked for before that has nothing to follow.
    var olderTurns: [String: Int] = [:]

    private func sync() {
        guard model.currentDesktop?.id == desktopId else { return }
        let computer = Computer(name: model.currentDesktop?.name ?? store.computer.name, status: status, canControl: model.confirmed ? model.canControl : store.computer.canControl)
        if store.computer != computer { store.computer = computer }
        if store.cloudOffer != cloudOffer { store.cloudOffer = cloudOffer }
        let phone = model.deviceFingerprint.map { AppStore.ControlRequest(fingerprint: String($0.prefix(12))) }
        if store.controlRequest != phone { store.controlRequest = phone }
        if store.savedAt != model.workspaceAt {
            store.savedAt = model.workspaceAt
            rereadWhatFailed()
        }
        if store.loadFailed != model.workspaceFailed { store.loadFailed = model.workspaceFailed }
        let settings = SettingsSummary(computers: model.desktops.count, notificationsOn: model.prefs.alertsOn && !model.prefs.alertsPaused,
                                       invitesLeft: model.invitesLeft, staysConnected: model.prefs.keepAlive,
                                       notificationsBlocked: model.notificationsBlocked, stayBlocked: model.stayBlocked())
        if store.settings != settings { store.settings = settings }
        // Allowed in iOS Settings since.
        if !model.notificationsBlocked, store.nextSteps == [.notificationsBlocked] { store.nextSteps = [] }
        syncRemoteApprovals()
        // Only a computer that has confirmed this phone says whether a request was denied.
        if model.desktopState["state"] as? String == "confirmed" { store.controlDenied(model.desktopState["requestDenied"] as? String == "control") }
        // Before the first state of a connection nothing new is known: the chips stay as they are.
        if let offered = model.desktopState["capabilities"] as? [String] {
            let sends = offered.contains("messageAttachments")
            if store.sendsPictures != sends { store.sendsPictures = sends }
            let queues = offered.contains("messageQueue")
            if store.offersQueue != queues { store.offersQueue = queues }
            let monos = offered.contains("monoSessions")
            if offersMonoSessions != monos {
                offersMonoSessions = monos
                if !monos { hiddenMonoSessions = [] }
                // Their pages were counted with other sessions in them.
                store.olderSessions.keys.forEach(dropOlder)
                // The list on screen may have come before this.
                shownWorkspace = nil
            }
        }
        if let text = model.lastWorkspaceJson, text != shownWorkspace {
            shownWorkspace = text
            let before = store.allSessions
            let workspace = Wire.workspace(JSON.object(text))
            store.monos = workspace.monos.filter { !deletedMonos.contains($0.id) }.map { mono in
                var mono = mono
                if mono.activity == .idle, store.marks.isUnread(mono.chat) { mono.activity = .unread(1) }
                return mono
            }
            store.sessions = workspace.sessions
            listedMonoSessions = workspace.listedMonoSessions
            if let sessions = workspace.monoSessions, offersMonoSessions { hiddenMonoSessions = sessions }
            showMonoSessions()
            sessionsLeft(before)
            store.folders = workspace.folders
            store.projectList = workspace.projects
            store.chief = workspace.chief
            store.inbox = workspace.inbox
            store.loaded = true
        }
        showMonoSessions()
        goBack()
        if let screen = model.pendingScreen {
            model.pendingScreen = nil
            show(screen)
        }
        if model.unknownLink {
            model.unknownLink = false
            if store.path.last != .preferences(.notFound) { store.path.append(.preferences(.notFound)) }
        }
        if let route = model.pendingRoute {
            model.pendingRoute = nil
            store.open(ChatRef(route.kind == "mono" ? .mono : .session, id: route.id, title: route.title))
        }
        if let id = desktopId {
            for kept in model.takeKeptReplies(id) { store.drafts[kept.chat] = kept.text }
        }
        openPending()
    }

    private func showMonoSessions() {
        let listed = Set(listedMonoSessions.map(\.id))
        let sessions = offersMonoSessions ? listedMonoSessions + hiddenMonoSessions.filter { !listed.contains($0.id) } : []
        if store.monoSessions != sessions { store.monoSessions = sessions }
    }

    /// Once the list is here or the computer cannot be reached, under the loading screen. A link or a notification that
    /// opened the app leads somewhere itself.
    private func goBack() {
        guard let place = lastPlace else { return }
        if model.pendingScreen != nil || model.pendingRoute != nil || model.pendingOpen != nil || model.unknownLink { lastPlace = nil; return }
        guard store.loaded || store.computer.status == .offline || store.computer.status == .noRelay else { return }
        lastPlace = nil
        store.goBack(to: place)
    }

    /// A notification or Live Activity of this computer, once its list is here or it cannot be reached.
    private func openPending() {
        guard let pending = model.pendingOpen, pending.desktopId == nil || pending.desktopId == desktopId else { return }
        guard store.loaded || store.computer.status == .offline || store.computer.status == .noRelay || pending == .settings else { return }
        model.pendingOpen = nil
        switch pending {
        case .settings: store.go(to: .notificationSettings)
        case .notification(let payload): store.go(to: Self.destination(payload))
        case .activity(let link):
            let chat = ChatRef(link.target == "mono" ? .mono : .session, id: link.chatId,
                               title: (link.target == "mono" ? store.mono(link.chatId)?.name : store.session(link.chatId)?.title) ?? (link.target == "mono" ? "Mono" : "Session"))
            switch link.destination {
            case .open: store.go(to: .chat(chat))
            case .reply: store.go(to: .reply(chat))
            case .answer:
                // Whatever waits there now.
                let asks = store.inbox.contains { if case .waiting(let waiting) = $0 { waiting.chat.id == chat.id && waiting.kind == .question } else { false } }
                store.go(to: asks ? .question(chat) : .approval(chat, id: nil))
            }
        }
    }

    /// The table of S225.
    static func destination(_ payload: NotificationPayload) -> AppStore.Destination {
        switch payload.kind {
        case .approval, .resolved: .approval(payload.chat, id: payload.requestId)
        case .browser: payload.requestId.map { .browser(payload.chat, id: $0) } ?? .approval(payload.chat, id: nil)
        case .question: .question(payload.chat)
        case .finished, .failed, .message, .delivery: .chat(payload.chat)
        case .test: .notificationSettings
        }
    }

    private func show(_ screen: AppScreen) {
        switch screen {
        case .home: store.path = []; store.tab = .home
        case .inbox: store.path = []; store.tab = .inbox
        case .sessions: store.path = []; store.tab = .sessions
        case .newSession: store.path = [.sessions(.new)]
        case .widgetSettings: store.tab = .settings; store.path = [.preferences(.widgets)]
        case .pair: store.path = []; store.tab = .settings
        }
    }

    /// The computer lists "approvals" among what it can do only while its "Remote approvals" toggle is on.
    func syncRemoteApprovals() {
        let on = model.remoteApprovals
        if store.remoteApprovals != on { store.remoteApprovals = on }
    }

    private var status: Computer.Status {
        switch model.linkStatus {
        case .confirmed: model.desktopOnline ? .online : .offline
        case .stopped, .needsLogin: .offline
        case .offline: .noRelay
        case .connecting: store.loaded ? .reconnecting : .connecting
        case .reconnecting, .pending: .reconnecting
        }
    }

    func refresh() async {
        // Retry: the link tries again now instead of waiting.
        if !model.confirmed || !model.desktopOnline { model.link?.wake() }
        await model.refreshWorkspace()
    }

    func reread() async throws {
        let before = model.workspaceAt
        await refresh()
        guard let read = model.workspaceAt, read != before, !model.workspaceFailed else { throw BackendError("\(store.computer.name) did not send its list") }
        sync()
    }

    func switchComputer() { model.switchTo(nil) }

    /// The machines the Chief reads, for what is known about linked computers. Empty without a Chief.
    var chiefMachines: [[String: Any]] = []

    // MARK: Chats

    func open(_ chat: ChatStore) {
        let target = ChatTarget(kind: chat.ref.kind == .mono ? "mono" : "session", id: chat.ref.id, title: chat.ref.title)
        model.setVisible(target)
        if let open = chats[chat.id] { open.link.start(); return }
        let link = ChatModel(target: target, app: model)
        let open = OpenChat(link)
        open.store = chat
        open.updates = link.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self, weak chat] _ in
                MainActor.assumeIsolated { if let chat { self?.show(chat) } }
            }
        chats[chat.id] = open
        chat.subtitle = subtitle(chat, busy: false)
        link.start()
        if chat.ref.kind == .mono { pollCards(chat, open) }
        // For the model and access under the chat; without it they stay hidden.
        Task { [weak self, weak chat] in if let chat { try? await self?.loadCatalog(chat) } }
    }

    func close(_ chat: ChatStore) {
        close(chat.id)
    }

    private func close(_ id: UUID) {
        guard let open = chats.removeValue(forKey: id) else { return }
        open.updates = nil
        open.cardPoll?.cancel()
        open.link.stop()
        // The same chat may still be open on a page below.
        let target = open.link.target
        if model.visibleChat?.conversationId == target.conversationId, !chats.values.contains(where: { $0.link.target.conversationId == target.conversationId }) {
            model.setVisible(nil)
        }
    }

    /// Shows what is known of the chat now, once its rows are read. Changes that come meanwhile are shown together.
    func show(_ chat: ChatStore) {
        guard let open = chats[chat.id] else { return }
        if open.reading { open.again = true; return }
        open.reading = true
        Task {
            repeat {
                open.again = false
                await showNow(chat)
            } while open.again
            open.reading = false
        }
    }

    func speaker(of chat: ChatStore) -> MonoSummary? {
        chat.ref.kind == .mono ? chat.ref.isChief ? store.chief : store.monos.first { $0.id == chat.ref.id } : nil
    }

    /// Returns when the chat shows it, or will as soon as its page has slid in.
    func showNow(_ chat: ChatStore) async {
        guard let open = chats[chat.id] else { return }
        let link = open.link
        open.asked += 1
        let number = open.asked
        let turns = link.earlier.turns + link.turns.map(\.json)
        let rows = await link.reader.rows(turns, speaker: speaker(of: chat), ref: chat.ref)
        guard number > open.shown else { return }
        open.shown = number
        chat.afterSlide { [weak self, weak chat] in if let chat { self?.show(chat, rows: rows, isEmpty: turns.isEmpty) } }
    }

    private func show(_ chat: ChatStore, rows: [ChatItem], isEmpty: Bool) {
        guard let open = chats[chat.id] else { return }
        let link = open.link
        var items = rows
        let hasOlder = link.earlier.more ?? link.older
        if chat.hasOlder != hasOlder { chat.hasOlder = hasOlder }
        let project = store.session(chat.ref.id)?.project
        let listed = Set(open.cards.map(\.id))
        let isNewList = open.approvalList != link.approvalLists
        open.approvalList = link.approvalLists
        // A request the browser card list covers is shown from that list, which says who may answer it.
        for approval in link.approvals where !listed.contains(approval.id) {
            // The computer sends a title and a text, no kind: shown as they are, never guessed. No `risk` is high.
            var request = ApprovalRequest(
                id: approval.id, chat: chat.ref, asker: chat.ref.title, kind: .unknown, risk: ApprovalRequest.Risk.wire(approval.risk) ?? .high,
                // The computer sends no such list for a Mono's chat and takes no such answer there: a Mono's steps,
                // passwords included, come as browser cards, which say who may allow them. So no Allow here, whether
                // or not that list has arrived.
                title: approval.label, summary: "", detail: approval.detail,
                desktopOnly: chat.ref.kind == .mono || (!approval.canAllow && !approval.truncated), at: nil
            )
            request.truncated = approval.truncated
            request.project = chat.ref.kind == .session ? project : nil
            if isNewList { store.stillWaits(request) }
            items.append(ChatItem(id: "approval/\(approval.id)", .approval(request)))
        }
        for card in open.cards { items.append(ChatItem(id: "browser/\(card.id)", .browser(card))) }
        if let question = link.question { items.append(ChatItem(id: "question/\(question.requestId)", .question(Self.request(question)))) }
        // First: whether a sent picture is certain to be of a message depends on it.
        if chat.isWorking != link.busy { chat.isWorking = link.busy }
        if chat.items != items { chat.items = items }
        let isNew = link.loaded && isEmpty
        if chat.isNew != isNew { chat.isNew = isNew }
        let limit = link.usageLimit.flatMap(Wire.usageLimit)
        if chat.usageLimit != limit { chat.usageLimit = limit }
        let instance = link.cloud.flatMap(Wire.cloudInstance)
        if chat.cloudInstance != instance { chat.cloudInstance = instance }
        let cloud = link.cloud.flatMap(Wire.sessionCloud)
        if chat.cloud != cloud { chat.cloud = cloud }
        let queue = link.queue.flatMap(Wire.queue)
        if chat.messageQueue != queue { chat.messageQueue = queue }
        let move = link.move.flatMap(Wire.moveReport)
        if chat.moveReport != move {
            // What the computer says now takes the place of what this phone only knows it asked.
            if move?.live == true || chat.moveReport?.live == true {
                returning.remove(chat.ref.id)
                leaving.remove(chat.ref.id)
            }
            chat.moveReport = move
        }
        if let unsent = link.unsent, let command = unsent["commandId"] as? String {
            let why = DroppedReason(unsent["reason"] as? String)
            chat.dropped(commandId: command, why: why)
            // Nothing is starting for it any more, unless the wake only takes long.
            if why != .wakeUnfinished, let id = store.cloudID(of: chat), store.cloud.actions[id]?.kind == .resume { store.cloud.actions[id] = nil }
            link.unsent = nil
        }
        if link.loaded, link.cloud == nil { returning.remove(chat.ref.id) }
        let back = returning.contains(chat.ref.id) ? Self.waitingToReturn(on: store.computer.name) : nil
        if chat.moveBack != back { chat.moveBack = back }
        if link.cloud != nil { leaving.remove(chat.ref.id) }
        let asked = leaving.contains(chat.ref.id)
        if chat.moveAsked != asked { chat.moveAsked = asked }
        if chat.ref.kind == .session {
            let context = store.session(chat.ref.id)?.context
            if chat.context != context { chat.context = context }
            let chips = chat.catalog.map { SessionChips(model: $0.current?.name, access: $0.accessLabel, context: context?.percent) }
            if chat.chips != chips { chat.chips = chips }
        }
        let subtitle = subtitle(chat, busy: link.busy)
        if chat.subtitle != subtitle { chat.subtitle = subtitle }
        // Only a change of the watch's own error: a frame must not wipe what a failed action says.
        if open.watchError != link.error { open.watchError = link.error; chat.error = link.error }
        if chat.unavailable != link.unavailable { chat.unavailable = link.unavailable }
    }

    func showAll(session: String) {
        for open in chats.values { if let chat = open.store, chat.ref.id == session { show(chat) } }
    }

    private static func waitingToReturn(on computer: String) -> MoveBack {
        MoveBack(phase: .waiting, steps: [
            CloudStep("asked", "Asked from this phone", .done),
            CloudStep("confirm", "Confirm on \(computer)", .attention, note: "Nothing is copied before that"),
            CloudStep("bring", "Bring the work back", .waiting),
            CloudStep("continue", "Continue on \(computer)", .waiting),
        ])
    }

    private func subtitle(_ chat: ChatStore, busy: Bool) -> String? {
        let ref = chat.ref
        let place = ref.kind == .session ? store.session(ref.id)?.subtitle : nil
        let online = ref.kind == .mono && store.computer.status == .online ? "Online" : nil
        let readOnly = store.computer.status == .online && !store.computer.canControl ? "Read only" : nil
        let state = chat.usageLimit != nil ? "Paused" : readOnly ?? (busy ? "Working" : online)
        let parts = [state, place].compactMap { $0 }.filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private static func request(_ prompt: QuestionPrompt) -> QuestionRequest {
        QuestionRequest(id: String(prompt.requestId), questions: prompt.questions.map { question in
            .init(
                id: question.id, prompt: question.prompt, options: question.options.map { .init(id: $0.id, label: $0.label, detail: $0.detail) },
                allowsSeveral: question.multiSelect, allowsOwnAnswer: question.allowCustom, header: question.header
            )
        }, deadline: prompt.autoResolveAt.map { Date(timeIntervalSince1970: $0 / 1000) })
    }

    private func link(_ chat: ChatStore) throws -> ChatModel {
        guard let link = chats[chat.id]?.link else { throw BackendError("This chat is not connected") }
        return link
    }

    func send(_ text: String, to chat: ChatStore) async throws {
        _ = try link(chat)
        try await send(OutgoingMessage(text: text), to: chat)
    }

    func stop(_ chat: ChatStore) async throws { try await link(chat).cancel() }

    func answer(_ request: ApprovalRequest, with answer: ApprovalPolicy.Answer) async throws {
        guard answer != .allowForSession else { throw BackendError("This computer cannot keep an approval") }
        guard let link = chats.values.first(where: { $0.link.approvals.contains { $0.id == request.id } })?.link else {
            throw SendRefused(code: "not_pending", message: "This was already answered")
        }
        do {
            try await model.answerApproval(conversationId: link.target.conversationId, requestId: request.id, allow: answer == .allowOnce)
        } catch {
            let refused = Self.refusal(error)
            if (refused as? SendRefused)?.code == "needs_desktop" { link.requireDesktop(request.id) }
            throw refused
        }
        link.approvals.removeAll { $0.id == request.id }
    }

    /// What the computer refused, with its code. A lost answer is `timeout` whether the wait or the connection ended.
    static func refusal(_ error: Error) -> Error {
        switch error {
        case LinkError.Desktop(let message, let code, _) where code == "timeout" || CommandIds.isNotAnswered(message, code: code):
            SendRefused(code: "timeout", message: "The computer did not answer. It may have done this.")
        case LinkError.SessionEnded: SendRefused(code: "timeout", message: "The connection was lost before the computer answered. It may have done this.")
        case LinkError.Desktop(let message, let code, _): SendRefused(code: code ?? "", message: message)
        default: error
        }
    }

    func answer(_ question: QuestionRequest, in chat: ChatStore, with answer: QuestionAnswer?) async throws {
        let link = try link(chat)
        guard let prompt = link.question, String(prompt.requestId) == question.id else { throw BackendError("This was already answered") }
        if let answer { try await link.answer(question: prompt, choices: answer.choices, custom: answer.own) } else { try await link.skip(question: prompt) }
    }
}

/// Owns the backend of the computer on screen: there is one at a time, and the one before is closed.
@MainActor
final class ShownComputer: ObservableObject {
    @Published private(set) var backend: LinkBackend?

    /// `id` is the model's current computer, or `nil` to show none.
    func follow(_ id: String?, _ model: AppModel) {
        guard id != backend?.desktopId else { return }
        backend?.close()
        backend = id == nil ? nil : LinkBackend(model: model)
    }
}

/// Shows the workspace once a computer has confirmed this phone, and `chooser` until then. It stays through a lost
/// connection, so the last data can still be read, and goes when the user switches computers or is signed out.
struct LinkedRoot<Chooser: View>: View {
    @EnvironmentObject private var model: AppModel
    @ViewBuilder let chooser: Chooser
    @StateObject private var shown = ShownComputer()

    var body: some View {
        // Not a Group: that one would run `onDisappear` for each view it swaps.
        ZStack {
            if let side = tooOld {
                TooOldView(side: side, retry: side == .app ? nil : { model.switchTo(model.currentDesktop) }, switchComputer: { model.switchTo(nil) })
            } else if let desktop = model.currentDesktop, blocked {
                LinkBlockedView(desktop: desktop)
            } else if let backend = shown.backend {
                ZptahUI.RootView(store: backend.store).id(backend.id)
            } else {
                chooser
            }
        }
        .onChange(of: model.currentDesktop?.id, initial: true) { follow() }
        .onChange(of: blocked) { follow() }
        .onDisappear { shown.follow(nil, model) }
    }

    /// The screens of a computer show from the moment it is picked (loading, then live), and go when the link stops.
    private func follow() { shown.follow(blocked ? nil : model.currentDesktop?.id, model) }

    /// Waiting for the computer's confirmation, refused, or signed out.
    private var blocked: Bool {
        switch model.linkStatus {
        case .stopped, .needsLogin, .pending: true
        default: false
        }
    }

    /// The link stopped because this app or the computer speaks an older protocol.
    private var tooOld: TooOldView.Side? {
        guard case .stopped(let reason, _) = model.linkStatus, let desktop = model.currentDesktop else { return nil }
        return switch reason {
        case "unsupported_proto": .app
        case "desktop_proto_older": .computer(name: desktop.name, version: desktop.appVersion)
        default: nil
        }
    }
}
