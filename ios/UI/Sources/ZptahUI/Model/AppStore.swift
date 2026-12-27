import Combine
import Foundation
import Observation
import UIKit

/// Everything the tab screens show.
@MainActor
@Observable
public final class AppStore {
    public enum Tab: String, CaseIterable, Sendable { case home, sessions, inbox, settings }

    public var computer: Computer {
        // Control or the link is gone: nothing of the vault stays, whatever page is open.
        didSet {
            if oldValue.status == .online, oldValue.canControl, !canAnswerNow { vault.lost(control: computer.status == .online) }
            if computer.canControl, !oldValue.canControl, controlAsk != .none {
                controlAsk = .none
                showsControlRequest = false
                succeeded = "This phone has Control now"
                toast = succeeded
            }
        }
    }
    public var monos: [MonoSummary] = []
    public var sessions: [SessionSummary] = []
    /// The sessions Monos started, for the Sessions tab and the search (capability `monoSessions`). Home has the user's own.
    public var monoSessions: [SessionSummary] = [] { didSet { remember(monoSessions) } }
    /// Each of those as it was last heard of, for a chat that is open when its session leaves the list.
    private var heard: [String: SessionSummary] = [:]
    /// The Chief's row on the Monos page; `nil` when it is off or the computer did not say.
    public var chief: MonoSummary?
    public var chiefCommands: ChiefCommands?
    /// Monos left out of the lists, on this phone only.
    public private(set) var hiddenMonos: Set<String> = []
    public var monoSheet: MonoSheet?
    /// Goes up when a change to a Mono has ended, saved or not: an open page of a Mono reads it again.
    public var monoChanges = 0
    /// The task board of each Mono read so far.
    public var monoBoards: [String: MonoBoard] = [:]
    /// The part of the details page to start at, and the name a new Mono starts with (samples).
    public var monoAnchor: String?
    public var monoDraftName: String?
    public var folders: [SessionFolder] = []
    public var projectList: [ProjectSummary] = []
    public var sessionFilter = SessionFilter()
    public var sessionSheet: SessionSheet?
    /// The row whose Archive and Delete are swiped open.
    public var swipedSession: String?
    /// By project id.
    public var olderSessions: [String: OlderSessions] = [:] {
        didSet { for page in olderSessions.values { remember(page.sessions.filter { $0.monoId != nil }) } }
    }
    /// A new session opens as soon as it started. Kept on this phone.
    public var opensNewSession = true
    public var inbox: [InboxItem] = []
    /// The computers of the account, and what is linked to the one shown.
    public var computers: [ComputerCard] = []
    public var peers: [LinkedPeer] = []
    /// What the search opens with (samples).
    public var searchDraft: String?
    /// The computers a new link can be made with. `computers` in the app; a sample shows fewer on the list itself.
    public var linkable: [ComputerCard] = []
    /// The server has said which computers the account has, and why its last answer did not come.
    public var computersRead = false
    public var computersProblem: ReadProblem?
    var allComputers: [ComputerCard] { linkable.isEmpty ? computers : linkable }
    /// When the workspace shown was read from the computer.
    public var savedAt: Date?
    /// The computer is connected and did not send its workspace.
    public var loadFailed = false
    /// The account has no computer.
    public var noComputers = false
    public var settings = SettingsSummary()
    /// What the first Home offers to do next.
    public var nextSteps: [NextStep] = []
    @ObservationIgnored public var turnOnNotifications: (() -> Void)?
    /// This phone, as the computer names it in a request for Control.
    public var controlRequest: ControlRequest?
    /// The request for Control. `computer.canControl` alone says whether the phone has it.
    public internal(set) var controlAsk: ControlAsk = .none
    /// `refused`: the request is gone and Control was not given. `denied`: the computer says its user said no.
    public enum ControlAsk: Hashable, Sendable { case none, waiting, refused, denied }
    /// The computer's state says a request for Control was denied.
    @ObservationIgnored var controlDenialStands = false
    @ObservationIgnored public var controlAskEvery: Duration = .seconds(15)
    public var showsControlRequest = false
    public var cloudOffer: CloudOffer = .unknown
    /// True once the first load is done: until then an empty list means "not known yet", not "nothing".
    public var loaded = false
    /// Whether the computer can keep an approval for the rest of the session. No computer can today.
    public var supportsAlwaysAllow = false
    /// False when the computer's "Remote approvals" toggle is off: nothing can be answered from here.
    public var remoteApprovals = true
    /// False when the computer takes no answers to browser cards from here. Other requests follow `remoteApprovals`.
    public var browserApprovals = true
    /// What happened to the last answer of a request, by `key`.
    public var answerStates: [String: AnswerState] = [:]
    /// Requests the computer answered `needs_desktop` to, by `key`: Allow stays off for them.
    public private(set) var needsDesktop: Set<String> = []
    /// A plan waiting for a go. No computer sends one yet.
    public var plan: PlanRequest?
    /// Where to read what was answered, below an empty Inbox. Only what this app can open is listed.
    public var lookBack: [LookBack] = []
    /// The sample app draws the states of a screen side by side, as the design does.
    public var showsStateGallery = false

    public struct LookBack: Hashable, Sendable {
        public var icon: String
        public var title: String
        public var subtitle: String
        public init(icon: String, title: String, subtitle: String) {
            self.icon = icon
            self.title = title
            self.subtitle = subtitle
        }
    }

    public var tab: Tab = .home {
        didSet {
            if tab != .inbox { answeredNotice = nil }
            notePlace()
        }
    }
    /// A notification was opened and its request is not waiting any more (S227).
    public var answeredNotice: String?
    /// The chat to open with the keyboard up (Reply on a Live Activity).
    @ObservationIgnored public var keyboardChat: ChatRef?
    /// What "Try again" does on the page that could not open (S228); `nil` when nothing can be tried again.
    public var retryPage: (() -> Void)?
    public var path: [Route] = [] {
        didSet {
            closeLeftChats()
            vaultPathChanged(from: oldValue)
            notePlace()
        }
    }
    public var toast: String?
    /// The mark of a toast that has its own, by its words.
    var toastMark: (text: String, icon: IconName)?
    /// The toast that reports something done, which gets a check.
    public var succeeded: String?

    /// The time the ages are counted from. Samples fix it.
    public var clock: () -> Date = { Date() }

    @ObservationIgnored public var backend: (any Backend)?
    /// The chats that pages on `path` opened, each with the place of its page.
    @ObservationIgnored private var openChats: [OpenedChat] = []
    private struct OpenedChat { let depth: Int; let page: Route?; let chat: ChatStore }
    @ObservationIgnored public var marks = LocalMarks()
    /// What the vault pages hold, and the rules for clearing it.
    @ObservationIgnored public let vault = VaultState()
    /// A "New session" whose answer was lost, kept whole: trying again repeats exactly it.
    public var unconfirmedStart: NewSessionDraft? { get { shelf.unconfirmedStart } set { shelf.unconfirmedStart = newValue } }

    /// Whether starting `draft` could make a second session beside one that may exist.
    public func mayStartAnother(_ draft: NewSessionDraft) -> Bool { unconfirmedStart != nil && unconfirmedStart != draft }

    /// One start. Until the computer answers it may have happened, also for a page opened meanwhile.
    public func startSession(_ draft: NewSessionDraft) async throws -> ChatRef? {
        guard let backend = sessionsBackend else { throw BackendError("Sessions cannot be started now") }
        let earlier = unconfirmedStart
        unconfirmedStart = draft
        do {
            let chat = try await backend.start(draft)
            unconfirmedStart = nil
            // Its first message: there is nothing before it, and nothing it could be taken for.
            if let chat, !draft.attachments.isEmpty { sentFiles?.remember(draft.text, draft.attachments, in: chat) }
            return chat
        } catch let lost as SendRefused where lost.code == "timeout" {
            throw lost
        } catch {
            unconfirmedStart = earlier
            throw error
        }
    }

    /// What the account and phone pages hold.
    @ObservationIgnored public let account = AccountState()
    /// What the project pages (files, changes, git) hold.
    @ObservationIgnored public let project = ProjectState()
    /// Words a page put into a chat's message box ("Ask Pixel to fix it").
    public var drafts: [ChatRef: String] = [:]
    /// The words waiting for this chat. The title may differ between the page that left them and this one.
    public func takeDraft(for chat: ChatRef) -> String? {
        guard let key = drafts.keys.first(where: { $0.kind == chat.kind && $0.id == chat.id }) else { return nil }
        return drafts.removeValue(forKey: key)
    }
    /// The app keeps one for each computer, so switching computers loses no words.
    @ObservationIgnored public var shelf = WritingShelf()

    private func remember(_ sessions: [SessionSummary]) {
        for session in sessions where heard[session.id] != session { heard[session.id] = session }
    }

    /// Whoever started them, each once.
    public var allSessions: [SessionSummary] {
        let own = Set(sessions.map(\.id))
        return sessions + monoSessions.filter { !own.contains($0.id) }
    }

    /// What is known of a session, also of one of a Mono that left the list or is on an older page.
    public func session(_ id: String) -> SessionSummary? {
        let has = { (session: SessionSummary) in session.id == id }
        return sessions.first(where: has) ?? monoSessions.first(where: has) ?? heard[id]
    }

    /// The name of the Mono that started it; `nil` for the user's own.
    func starter(of session: SessionSummary) -> String? {
        session.monoId.map { id in mono(id)?.name ?? (chief?.id == id ? chief?.name : nil) ?? "Mono" }
    }

    /// The name of the chat now: the page was opened with a name that a rename since has made old.
    public func title(of ref: ChatRef) -> String {
        let now = ref.kind == .session ? session(ref.id)?.title : mono(ref.id)?.name
        return now.flatMap { $0.isEmpty ? nil : $0 } ?? ref.title
    }

    /// A page of `ref`, with what was left unsent there.
    public func page(of ref: ChatRef) -> ChatStore {
        let chat = ChatStore(ref, writing: shelf.writing(ref))
        chat.sent = sentFiles
        chat.pictures = pictures
        return chat
    }
    /// The pictures sent from this phone to this computer.
    @ObservationIgnored public var sentFiles: SentFilesOfComputer?
    /// The computer has the capability `messageQueue`: the messages waiting there are shown.
    public var offersQueue = false
    /// The computer names the files of a message and sends its pictures (capability `messageAttachments`).
    public var sendsPictures = false
    /// The pictures this computer sent.
    @ObservationIgnored private(set) lazy var pictures = RemotePictures(kept: sentFiles) { [weak self] ask, side in
        guard let backend = self?.transcript else { throw PictureFailure.offline }
        return try await backend.picture(ask, maxSide: side)
    }
    public let computerSettings = ComputerSettingsState()
    public let terminal = TerminalState()
    /// What the computer was asked and has not answered.
    @ObservationIgnored let changes = PendingChanges()
    public let cloud = CloudPageState()
    /// Approvals on their way to the computer, so a second tap does nothing.
    private(set) var answering: Set<String> = []

    public init(computer: Computer) {
        self.computer = computer
        hiddenMonos = marks.hiddenMonos
        changes.computer = { [weak self] in self?.computer.name ?? "the computer" }
        // Here and not in a view, so it holds whatever is on screen.
        lifecycle = [
            NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)
                .sink { [weak self] _ in MainActor.assumeIsolated { self?.vault.resignedActive() } },
            NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)
                .sink { [weak self] _ in MainActor.assumeIsolated { self?.vault.enteredBackground() } },
        ]
    }

    @ObservationIgnored private var lifecycle: [AnyCancellable] = []

    /// A value is shown only while its page is on top; a form keeps what was typed only while its page is in the path,
    /// and keeps the value only while nothing covers it.
    private func vaultPathChanged(from old: [Route]) {
        if case .vault(.entry)? = old.last, path.last != old.last { vault.leftEntry() }
        guard old.contains(where: \.isVaultForm) else { return }
        if !path.contains(where: \.isVaultForm) {
            vault.endForm()
        } else if path.last?.isVaultForm != true {
            vault.coverForm()
        }
    }

    var shownMonos: [MonoSummary] { monos.filter { !hiddenMonos.contains($0.id) } }

    public func setHidden(_ hidden: Bool, mono id: String) {
        if hidden { hiddenMonos.insert(id) } else { hiddenMonos.remove(id) }
        marks.hiddenMonos = hiddenMonos
    }

    func markRead(_ chat: ChatRef) {
        marks.setUnread(false, chat)
        if let at = monos.firstIndex(where: { $0.chat.kind == chat.kind && $0.id == chat.id }), case .unread = monos[at].activity { monos[at].activity = .idle }
    }

    public enum NextStep: Hashable, Sendable {
        case notifications, selection
        /// iOS was asked just now and said no.
        case notificationsBlocked
    }

    public struct ControlRequest: Hashable, Sendable {
        /// This phone's fingerprint, as the computer shows it.
        public var fingerprint: String
        public init(fingerprint: String) { self.fingerprint = fingerprint }
    }

    /// Pages that open on top of the tabs.
    public enum Route: Hashable, Sendable {
        case chat(ChatRef)
        // One case per area of the app; its pages are listed in `Screens/<Area>/<Area>Route.swift`.
        case account(SignInRoute)
        case pairing(PairingRoute)
        case computers(ComputersRoute)
        case transcript(TranscriptRoute)
        case monos(MonosRoute)
        case chief(ChiefRoute)
        case approvals(ApprovalsRoute)
        case sessions(SessionsRoute)
        case vault(VaultRoute)
        case files(FilesRoute)
        case changes(ChangesRoute)
        case terminal(TerminalRoute)
        case cloud(CloudRoute)
        case computerSettings(ComputerSettingsRoute)
        case preferences(PreferencesRoute)
        /// Designed, not built yet: a later phase adds the page.
        case upcoming(String)
        /// Something that exists and cannot be shown here, and why.
        case unavailable(title: String, reason: String)
    }

    var badge: String? { Format.badge(inbox.count) }
    var selectionBackend: (any SelectionBackend)? { backend as? any SelectionBackend }
    var computersBackend: (any ComputersBackend)? { backend as? any ComputersBackend }
    var projects: [String] { Array(Set(sessions.map(\.project) + projectList.map(\.name))).sorted() }

    /// Why nothing about a session can be changed from here.
    var sessionsBackend: (any SessionsBackend)? { backend as? any SessionsBackend }

    /// Runs one change to the session list and says how it went.
    func change(_ key: String, doing: String, done: String, failed: String, check: ((any SessionsBackend) async throws -> Bool)? = nil,
                applied: (() -> Void)? = nil, _ action: @escaping (any SessionsBackend) async throws -> Void) {
        guard canAnswerNow, let backend = sessionsBackend else { toast = cannotChange; return }
        perform(key, doing: doing, done: done, failed: failed, check: check.map { check in { try await check(backend) } }, applied: applied) { try await action(backend) }
    }

    /// What `chat` runs with, with the choice that is on its way to the computer laid over it.
    func catalog(of chat: ChatStore) -> ModelCatalog? {
        chat.catalog.map { changes.choices(under: chat.key(""), as: SessionChange.self).reduce($0) { $0.applying($1) } }
    }

    /// Changes what a chat runs with. The choice shows at once, and stays only when the computer has it.
    @discardableResult
    func configure(_ change: SessionChange, in chat: ChatStore, finished: (() -> Void)? = nil) -> Task<Void, Never>? {
        guard canAnswerNow, let composer else { toast = cannotChange; return nil }
        // Another account of a session is another session: what this one runs with does not tell whether it was made.
        let opensNew = if case .account = change { chat.ref.kind == .session } else { false }
        let shows = if case .compactWindow = change { false } else { !opensNew }
        return perform(chat.key(change.field), choice: change, failed: change.failed, check: shows ? {
            let fresh = ChatStore(chat.ref)
            try await composer.loadCatalog(fresh)
            guard let catalog = fresh.catalog else { throw BackendError("\(self.computer.name) sent no models") }
            chat.catalogReads += 1
            chat.catalog = catalog
            return catalog.has(change)
        } : nil, applied: { self.share(chat) }, finished: { _ in finished?() }) {
            try await composer.configure(change, in: chat)
        }
    }

    /// The other open pages of the same chat show the same model.
    private func share(_ chat: ChatStore) {
        for opened in openChats where opened.chat !== chat && opened.chat.ref.kind == chat.ref.kind && opened.chat.ref.id == chat.ref.id {
            opened.chat.catalogReads += 1
            opened.chat.catalog = chat.catalog
        }
    }

    func open(_ page: SettingsPage) {
        path.append(settingsRoute(page.title))
    }

    /// The page `page` came on screen and shows `chat`. It stays connected under the pages opened on top, and is closed
    /// when its own page leaves the path, also when the same chat is still open on another page.
    func connect(_ chat: ChatStore, on page: Route) {
        if !openChats.contains(where: { $0.chat === chat }) {
            let place = path.lastIndex(of: page)
            openChats.append(OpenedChat(depth: place.map { $0 + 1 } ?? path.count, page: place == nil ? path.last : page, chat: chat))
        }
        backend?.open(chat)
    }

    private func closeLeftChats() {
        let left = openChats.filter { opened in opened.depth > path.count || (opened.depth > 0 && path[opened.depth - 1] != opened.page) }
        guard !left.isEmpty else { return }
        openChats.removeAll { opened in left.contains { $0.chat === opened.chat } }
        for opened in left { backend?.close(opened.chat) }
    }

    /// Where a notification or a Live Activity leads (S225). What it names comes from outside the app: it is only ever
    /// one of these places, and a chat the computer does not have shows as not available.
    public enum Destination: Hashable, Sendable {
        case chat(ChatRef)
        case reply(ChatRef)
        case approval(ChatRef, id: String?)
        case browser(ChatRef, id: String)
        case question(ChatRef)
        case notificationSettings
    }

    public func go(to destination: Destination) {
        answeredNotice = nil
        // The computer's list is here and current, and this session is not waiting any more.
        let settled = { (chat: ChatRef) in
            chat.kind == .session && self.loaded && self.computer.status == .online && !self.inbox.contains { $0.chat.id == chat.id }
        }
        switch destination {
        case .chat(let chat):
            path = [.chat(chat)]
        case .reply(let chat):
            keyboardChat = chat
            path = [.chat(chat)]
        case .approval(let chat, _) where settled(chat), .question(let chat) where settled(chat):
            path = []
            tab = .inbox
            answeredNotice = "It was answered or ended on \(computer.name)."
        case .approval(let chat, let id):
            // With approvals off the chat says where to answer (S226).
            path = remoteApprovals ? [.chat(chat), .approvals(.request(chat, id: id))] : [.chat(chat)]
        case .browser(let chat, let id):
            path = [.chat(chat), .approvals(.browser(chat, id: id))]
        case .question(let chat):
            path = [.chat(chat), .approvals(.question(chat))]
        case .notificationSettings:
            path = [.preferences(.notifications)]
        }
    }

    public func open(_ chat: ChatRef) {
        marks.setUnread(false, chat)
        path.append(.chat(chat))
    }

    /// Shows a Mono as unread on this phone until it is opened again.
    func markUnread(_ chat: ChatRef) {
        marks.setUnread(true, chat)
        if let at = monos.firstIndex(where: { $0.chat.kind == chat.kind && $0.id == chat.id }) { monos[at].activity = .unread(1) }
    }

    /// Goes back to the chat under the pages that are open, with `text` in its box.
    func reply(_ text: String, in chat: ChatRef) {
        drafts[chat] = text
        if let at = path.lastIndex(of: .chat(chat)) { path.removeSubrange((at + 1)...) }
    }

    /// The chat that takes what is selected on a page opened from it: the nearest one under the page. Without one, or when
    /// nothing can be typed there now, there is nothing to add to.
    var chatTakingSelection: ChatRef? {
        guard canAnswerNow else { return nil }
        return path.reversed().lazy.compactMap { if case .chat(let chat) = $0 { chat } else { nil } }.first
    }

    /// Names lines of a file in the message box of `chat` and goes back there, with the keyboard up.
    func addToChat(_ path: String, lines: ClosedRange<Int>, in chat: ChatRef) {
        let writing = shelf.writing(chat)
        writing.draft = SelectionText.paragraph(SelectionText.reference(path, lines: lines), after: writing.draft)
        keyboardChat = chat
        if let at = self.path.lastIndex(of: .chat(chat)) { self.path.removeSubrange((at + 1)...) }
    }

    public func mono(_ id: String) -> MonoSummary? { monos.first { $0.id == id } }

    var canAnswerNow: Bool { computer.canControl && computer.status == .online }

    /// The computer reuses request ids, so what is remembered about one includes what it asked.
    static func key(_ request: ApprovalRequest) -> String { [request.chat.id, request.id, request.title, request.detail].joined(separator: "\u{0}") }
    static func key(_ card: BrowserApproval) -> String { [card.chat.id, card.id, card.headline].joined(separator: "\u{0}") }

    func state(_ request: ApprovalRequest) -> AnswerState? { answerStates[Self.key(request)] }
    func state(_ card: BrowserApproval) -> AnswerState? { answerStates[Self.key(card)] }

    /// The request with what the computer said about it since.
    func resolved(_ request: ApprovalRequest) -> ApprovalRequest {
        var request = request
        if needsDesktop.contains(Self.key(request)) { request.needsDesktop = true }
        return request
    }

    func resolved(_ card: BrowserApproval) -> BrowserApproval {
        var card = card
        if needsDesktop.contains(Self.key(card)) { card.needsDesktop = true }
        return card
    }

    func answers(for request: ApprovalRequest) -> [ApprovalPolicy.Answer] {
        guard remoteApprovals else { return [] }
        return ApprovalPolicy.answers(for: resolved(request), canControl: canAnswerNow, supportsAlwaysAllow: supportsAlwaysAllow)
    }

    func answers(for card: BrowserApproval) -> [ApprovalPolicy.BrowserAnswer] {
        ApprovalPolicy.answers(for: resolved(card), canControl: canAnswerNow, remoteApprovals: remoteApprovals && browserApprovals)
    }

    /// The computer listed the request again, so an answer that could not be confirmed did not reach it.
    public func stillWaits(_ request: ApprovalRequest) { unlock(Self.key(request)) }
    public func stillWaits(_ card: BrowserApproval) { unlock(Self.key(card)) }
    private func unlock(_ id: String) { if answerStates[id] == .unconfirmed { answerStates[id] = nil } }

    func answer(_ request: ApprovalRequest, with answer: ApprovalPolicy.Answer) async {
        // The buttons follow the policy; checked again here so nothing else can get around it.
        guard answers(for: request).contains(answer), let backend else { return }
        await deliver(Self.key(request), denies: answer == .deny) { try await backend.answer(request, with: answer) }
    }

    func answer(_ card: BrowserApproval, with answer: ApprovalPolicy.BrowserAnswer) async {
        guard answers(for: card).contains(answer), let backend = backend as? any ApprovalsBackend else { return }
        await deliver(Self.key(card), denies: answer == .deny) { try await backend.answer(card, with: answer) }
    }

    private func deliver(_ id: String, denies: Bool, _ send: () async throws -> Void) async {
        guard answering.insert(id).inserted else { return }
        defer { answering.remove(id) }
        answerStates[id] = .sent
        do {
            try await send()
            answerStates[id] = nil
            let done = denies ? "Denied" : "Answer sent"
            succeeded = done
            toast = done
        } catch let refused as SendRefused {
            switch refused.code {
            case "needs_desktop":
                needsDesktop.insert(id)
                answerStates[id] = .needsDesktop
            case "not_pending", "not_found": answerStates[id] = .gone
            case "read_only": answerStates[id] = .readOnly
            case "timeout":
                answerStates[id] = .unconfirmed
                toast = refused.message
            default:
                answerStates[id] = nil
                changes.report("The answer was not sent", refused.message)
            }
        } catch let error as BackendError {
            answerStates[id] = nil
            changes.report("The answer was not sent", error.localizedDescription)
        } catch {
            // The answer may have arrived: say so instead of offering to send it again as if it had not.
            answerStates[id] = .unconfirmed
            toast = error.localizedDescription
        }
    }
}

/// What the user has typed or picked for one chat and not sent. It outlives the page, so leaving a chat loses
/// nothing, and a message still on its way is known to the page that is opened next.
@MainActor
@Observable
public final class Writing {
    var draft = "" { didSet { if draft != oldValue { changed?() } } }
    var replyTo: String? { didSet { if replyTo != oldValue { changed?() } } }
    var attachments: [ComposerAttachment] = []
    var unsent: UnsentMessage? { didSet { if unsent != oldValue { changed?() } } }
    var question: QuestionDraft?
    var queueEdit: QueueEdit? { didSet { if queueEdit != oldValue { changed?() } } }
    var sending = false
    /// A message with files that is not in the chat yet.
    var outgoing: OutgoingFiles? { didSet { if outgoing != oldValue { changed?() } } }
    /// A message that went along with the start of a cloud instance and is not in the chat yet.
    var waking: WakingMessage? { didSet { if waking?.text != oldValue?.text { changed?() } } }
    var hiddenMove: HiddenMove? { didSet { if hiddenMove != oldValue { changed?() } } }
    /// For the shelf, which keeps the words on disk.
    @ObservationIgnored var changed: (() -> Void)?
    public init() {}
}

/// The unsent words of every chat of one computer. With a disk they outlive the app.
@MainActor
@Observable
public final class WritingShelf {
    @ObservationIgnored private var chats: [ChatRef: Writing] = [:]
    var unconfirmedStart: NewSessionDraft?
    @ObservationIgnored private var disk: (store: WritingDisk, computer: String)?
    /// What the file holds; `nil` while it cannot be read, and then nothing is written over it.
    @ObservationIgnored private var kept: WritingDisk.Kept?
    @ObservationIgnored private var isChanged = false
    @ObservationIgnored private var later: Task<Void, Never>?
    @ObservationIgnored private var leaving: AnyCancellable?
    /// Typing writes the file once it rests this long.
    @ObservationIgnored var rest: Duration = .milliseconds(600)

    public init() {}

    public init(disk: WritingDisk, computer: String) {
        self.disk = (disk, computer)
        kept = disk.read(computer)
        leaving = NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.save() } }
    }

    /// Where the app was when it last ran.
    public var lastPlace: AppStore.Place? { read(); return kept?.place }

    func writing(_ ref: ChatRef) -> Writing {
        // The title of a chat can change while its words wait.
        let key = ChatRef(ref.kind, id: ref.id, title: "")
        if let held = chats[key] { return held }
        let new = Writing()
        chats[key] = new
        read()
        if let old = kept?.chats.first(where: { $0.isMono == (key.kind == .mono) && $0.id == key.id }) { new.restore(old) }
        new.changed = { [weak self, weak new] in if let new { self?.note(new, key) } }
        return new
    }

    private func read() { if kept == nil, let disk { kept = disk.store.read(disk.computer) } }

    private func note(_ writing: Writing, _ chat: ChatRef) {
        guard disk != nil else { return }
        read()
        guard var all = kept else { return }
        let now = writing.kept(chat)
        all.chats.removeAll { $0.isMono == now.isMono && $0.id == now.id }
        if !now.isEmpty { all.chats.append(now) }
        change(to: all, atOnce: now.isEmpty)
    }

    func note(_ place: AppStore.Place) {
        guard disk != nil else { return }
        read()
        guard var all = kept, all.place != place else { return }
        all.place = place
        change(to: all, atOnce: false)
    }

    private func change(to new: WritingDisk.Kept, atOnce: Bool) {
        guard new != kept else { return }
        kept = new
        isChanged = true
        later?.cancel()
        // A message that was sent, or words that were deleted, must not come back.
        if atOnce { return save() }
        let rest = rest
        later = Task { [weak self] in
            try? await Task.sleep(for: rest)
            if !Task.isCancelled { self?.save() }
        }
    }

    /// Writes what is not written yet.
    func save() {
        later?.cancel()
        later = nil
        guard isChanged, let disk, let kept else { return }
        isChanged = false
        disk.store.write(kept, for: disk.computer)
    }

    /// Nothing is kept from here on, also not by a page that still holds this shelf.
    public func detach() {
        later?.cancel()
        later = nil
        disk = nil
        kept = nil
        leaving = nil
    }
}

/// One open chat.
@MainActor
@Observable
public final class ChatStore: Identifiable {
    /// One per opened page, never used again. An address would be, once this object is gone.
    public nonisolated let id = UUID()
    public nonisolated let ref: ChatRef
    public var items: [ChatItem] = [] { didSet { findSentFiles() } }
    /// The files of the messages sent from this phone, by item.
    public internal(set) var knownFiles: [String: KnownFiles] = [:]
    @ObservationIgnored var sent: SentFilesOfComputer?
    @ObservationIgnored var pictures: RemotePictures?
    /// The message with files that is on its way, shown under the others.
    public var outgoing: OutgoingFiles? { get { writing.outgoing } set { writing.outgoing = newValue } }
    /// The computer said there is nothing in this chat yet.
    public var isNew = false
    /// "Working · storefront"
    public var subtitle: String?
    public var isWorking = false { didSet { if isWorking != oldValue { findSentFiles() } } }
    public var error: String?
    /// The computer will not show this conversation, and why.
    public var unavailable: Unavailable?

    public enum Unavailable: Hashable, Sendable { case notAvailable, notSelected }
    /// Opens at the first message instead of the last one.
    public var opensAtTop = false
    /// What the user has not sent yet; the same for every page of this chat.
    let writing: Writing
    public var draft: String { get { writing.draft } set { writing.draft = newValue } }
    private(set) var sending: Bool { get { writing.sending } set { writing.sending = newValue } }
    public var sheet: ChatSheet?
    /// There are turns before the first one shown.
    public var hasOlder = false
    public var loadingOlder = false
    /// The page before the first turn did not come. It is asked for again only by a tap, or once the computer is back.
    public var olderFailed = false
    /// The message being replied to.
    public var replyTo: String? { get { writing.replyTo } set { writing.replyTo = newValue } }
    /// Too many taps reached the computer at once; goes away by itself.
    public var throttled = false
    /// The latest message is further down although the list did not scroll there yet.
    public var jumpVisible = false
    /// The model, access and context of a session, under its last message.
    public var chips: SessionChips?
    /// This phone's reactions, by item.
    public var reactions: [String: String] = [:]

    /// Where the user is in the pending question.
    public var questionDraft: QuestionDraft? { get { writing.question } set { writing.question = newValue } }
    /// The last answer to a question did not reach the computer.
    public var answerFailed = false
    /// The failed answer got no reply: the computer may have it.
    public var answerUnconfirmed = false

    /// Files being read and made smaller for the next message, which waits for them.
    public private(set) var readingFiles = 0
    private var readingTurn = 0

    /// Reads files off the main thread and hands over what came of it, unless the wait was given up meanwhile.
    public func readFiles<T>(_ count: Int, _ read: () async -> T, take: (T) -> Void) async {
        let turn = readingTurn
        readingFiles += count
        let result = await read()
        guard turn == readingTurn else { return }
        readingFiles -= count
        take(result)
    }

    /// Gives up on files that take too long, such as a photo that is still in iCloud.
    func stopReadingFiles() {
        readingTurn += 1
        readingFiles = 0
    }

    /// Files waiting to go with the next message.
    public var attachments: [ComposerAttachment] { get { writing.attachments } set { writing.attachments = newValue } }
    /// What could not be added, until the next try.
    public var notices: [ComposerNotice] = []
    /// A short word about the last thing added ("Photo scaled to 2048 px").
    public var info: String?
    /// Held until the turn ends. No computer sends this yet.
    public var queued: [QueuedMessage] = []
    /// The messages the computer holds until the agent can take them; `nil` when none wait or it does not say.
    public var messageQueue: MessageQueue?
    /// Words being written over one of them.
    public var queueEdit: QueueEdit? { get { writing.queueEdit } set { writing.queueEdit = newValue } }
    /// Whether there is something to open the list for.
    var showsQueue: Bool { messageQueue?.isEmpty == false || queueEdit != nil }
    public var unsent: UnsentMessage? { get { writing.unsent } set { writing.unsent = newValue } }
    public var usageLimit: UsageLimit?
    /// The models, accounts and access modes of this chat; `nil` until the computer told.
    public var catalog: ModelCatalog?
    /// Goes up with each read of `catalog` and each change to it: an answer to an older read is dropped.
    @ObservationIgnored public var catalogReads = 0
    /// Usage of the accounts, by account id.
    public var usage: [String: AccountUsage] = [:]
    public var context: ContextUse?
    /// "Docker sandbox", for a chat that runs in the cloud.
    public var cloudInstance: String?
    public var cloudPrice: String?
    public var cloud: SessionCloud?
    /// A message of this chat was sent along with a start: it goes on when the instance is ready.
    public var wakeSent = false
    public var moveBack: MoveBack?
    /// How a move stands as the computer says it; `nil` when none, or it does not say.
    public var moveReport: MoveReport?
    var shownMove: MoveReport? { moveReport.map(HiddenMove.init) == writing.hiddenMove && moveReport?.live == false ? nil : moveReport }
    /// Puts an ending away. It stays away when the chat is opened again.
    public func hideMove() { if let moveReport, !moveReport.live { writing.hiddenMove = HiddenMove(moveReport) } }
    /// The command id of the last message that asked for a wake, set by the backend as it sends.
    public var sendingCommandId: String?
    /// A move to the cloud was asked and the computer says nothing more about it.
    public var moveAsked = false
    /// The design's side-by-side states, in the sample app only.
    public enum CloudGallery: Sendable { case bars, refusals, stopRequested }
    public var cloudGallery: CloudGallery?
    public var dictation: DictationState?
    /// "draft" or "btw": the next message goes as that command.
    public var armed: String?
    /// Opens the keyboard when the chat appears.
    public var wantsKeyboard = false

    /// How long a page slides in for, as far as the eye can tell.
    nonisolated static let slide = Duration.milliseconds(350)
    @ObservationIgnored private var slides = false
    @ObservationIgnored private var held: (() -> Void)?

    /// The page of this chat starts to slide in.
    func slideIn(for time: Duration = ChatStore.slide) {
        guard !slides else { return }
        slides = true
        Task {
            try? await Task.sleep(for: time)
            slides = false
            let show = held
            held = nil
            show?()
        }
    }

    /// Runs `show` now, or once the page has slid in: drawing the first messages takes long enough to stop it halfway.
    /// Of several, only the last one runs.
    public func afterSlide(_ show: @escaping () -> Void) {
        if slides { held = show } else { show() }
    }

    public init(_ ref: ChatRef, writing: Writing? = nil) {
        self.ref = ref
        self.writing = writing ?? Writing()
        wakeSent = self.writing.waking != nil
    }

    public func add(_ files: [ComposerAttachment]) {
        let result = AttachmentRules.add(files, to: attachments)
        attachments = result.attachments
        notices = result.notices
    }

    /// Words that come from elsewhere (a queued message, a report) go after what is already typed.
    func put(_ text: String) {
        let typed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        if typed.isEmpty { draft = text } else if typed != text.trimmingCharacters(in: .whitespacesAndNewlines) { draft += "\n\n" + text }
    }

    /// "Add to chat": selected words of an answer as a quote after what is typed. Nothing is sent.
    func quote(_ words: String) { draft = SelectionText.quote(words, after: draft) }

    /// Whether `words` are a whole paragraph, cell or block of code of an answer here, and not of a card.
    func isAnswer(_ words: String) -> Bool {
        items.reversed().contains { if case .text(let text) = $0.content { MarkdownContent.of(text).shows(words) } else { false } }
    }

    /// Words another page left for this chat. `true` when there were some.
    func takeDraft(of store: AppStore) -> Bool {
        guard let text = store.takeDraft(for: ref) else { return false }
        put(text)
        return true
    }

    public func note(_ notice: ComposerNotice) {
        notices.removeAll { $0.id == notice.id }
        notices.append(notice)
    }

    var canSend: Bool { !sending && readingFiles == 0 && (!attachments.isEmpty || !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) }

    /// Sends the draft. It is cleared only once the computer has it, and only if the user has not typed on. A refused
    /// message is kept as `unsent`; one that would wake a cloud instance asks first.
    func send(with backend: any Backend, computer: String = "The computer") async {
        guard canSend else { return }
        let sent = draft
        let quoted = replyTo
        let files = attachments
        let taken = {
            if self.draft == sent { self.draft = "" }
            if self.replyTo == quoted { self.replyTo = nil }
            self.attachments.removeAll { file in files.contains { $0.id == file.id } }
        }
        await deliver(Self.message(sent, replyingTo: quoted), files, wake: false, command: armed, with: backend, computer: computer, taken: taken)
    }

    /// One try. `taken` runs when the message has left the box: delivered, or kept as unsent.
    /// `true` when it arrived, `false` when it did not, `nil` when that is not known.
    @discardableResult
    func deliver(_ text: String, _ files: [ComposerAttachment], wake: Bool, command: String? = nil, with backend: any Backend, computer: String, taken: () -> Void = {}) async -> Bool? {
        guard !sending else { return false }
        // An earlier try of this same message, and what the chat held when it was first sent.
        let earlier = unsent.flatMap { $0.text == text && $0.attachments == files && $0.command == command ? $0 : nil }
        let before = earlier.map(\.before) ?? sentBefore
        sending = true
        defer { sending = false }
        sendingCommandId = nil
        notices = []
        info = nil
        // With files it leaves the box at once and is seen in the chat; when it does not go it comes back.
        let inChat = !files.isEmpty && command == nil
        let box = (draft: draft, replyTo: replyTo, files: attachments, unsent: unsent)
        var record: UUID?
        if inChat {
            record = showOutgoing(text, files, after: lastSentAt)
            taken()
            findSentFiles()
        }
        /// Not sent. `boxed`: back into the box, as it was.
        func back(boxed: Bool) {
            if inChat { outgoing = nil }
            if let record { sent?.all.drop([record]) }
            guard inChat, boxed else { return }
            if draft != box.draft { if draft.isEmpty { draft = box.draft } else { put(box.draft) } }
            if replyTo == nil { replyTo = box.replyTo }
            if unsent == nil { unsent = box.unsent }
            attachments = box.files + attachments.filter { file in !box.files.contains { $0.id == file.id } }
        }
        do {
            if let command, let composer = backend as? any ComposerBackend {
                guard files.isEmpty else { throw BackendError("Remove the files to save a draft or ask a side question") }
                info = try await composer.run(command, enabled: nil, text: text, in: self) ?? (command == "draft" ? "Draft saved" : "The answer opens on the computer")
                if armed == command { armed = nil }
            } else if files.isEmpty, !wake {
                try await backend.send(text, to: self)
            } else if let composer = backend as? any ComposerBackend {
                try await composer.send(OutgoingMessage(text: text, attachments: files, wake: wake), to: self)
            } else {
                throw BackendError("This computer cannot take attachments")
            }
            if inChat {
                if let record { sent?.all.taken(record) }
            } else {
                taken()
            }
            // Only this one: a message still waiting is not dropped because another went.
            if earlier != nil { unsent = nil }
            if wake, command == nil {
                writing.waking = WakingMessage(text: text, attachments: files, since: Date(), before: before, commandId: sendingCommandId)
                wakeSent = true
            }
            if inChat { outgoingTaken() }
            error = nil
            return true
        } catch let refused as SendRefused {
            error = nil
            if refused.code == "wake_required", !wake {
                back(boxed: true)
                sheet = .wake(WakeRequest(action: .send(text: text, attachments: files), instance: cloudInstance ?? "Cloud instance", price: cloudPrice))
            } else {
                if !inChat {
                    taken()
                } else if refused.code == "timeout" {
                    // It may be in the chat, or get there: then with its pictures.
                    if let record { sent?.all.taken(record) }
                    outgoing = nil
                } else {
                    back(boxed: false)
                }
                var held = UnsentMessage(text: text, attachments: files, problems: [.of(refused.code, computer: computer, message: refused.message)])
                held.wake = wake
                held.command = command
                held.lost = refused.code == "timeout" || earlier?.lost == true
                held.kept = earlier?.kept == true
                held.doubt = earlier?.doubt == true
                held.before = before
                if wake { held.commandId = sendingCommandId ?? earlier?.commandId }
                keep(held)
            }
            return refused.code == "timeout" ? nil : false
        } catch {
            back(boxed: true)
            self.error = error.localizedDescription
            return false
        }
    }

    /// The entries whose button already sent a message ("Try again", a choice).
    private(set) var repliedTo: Set<String> = []

    /// Sends what a button of `item` stands for, once; again only after it failed.
    func reply(_ text: String, to item: String, with backend: any Backend) async {
        guard !sending, repliedTo.insert(item).inserted else { return }
        sending = true
        defer { sending = false }
        do {
            try await backend.send(text, to: self)
            error = nil
        } catch {
            repliedTo.remove(item)
            self.error = error.localizedDescription
        }
    }

    /// The quoted words above the answer, as the web app sends a reply.
    static func message(_ text: String, replyingTo quoted: String?) -> String {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let quoted else { return text }
        let short = PlainPreview.lines(quoted, max: 280)
        guard !short.isEmpty else { return text }
        return short.split(separator: "\n", omittingEmptySubsequences: false).map { "> \($0)" }.joined(separator: "\n") + "\n\n" + text
    }

    func run(_ action: () async throws -> Void) async {
        do { try await action(); error = nil } catch { self.error = error.localizedDescription }
    }
}
