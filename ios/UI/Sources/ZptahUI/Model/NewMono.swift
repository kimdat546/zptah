/// What New Mono offers besides the name, look, projects and browser.
public struct NewMonoOptions: Hashable, Sendable {
    /// The models, accounts and access modes of the computer, with no model chosen and the access a new Mono gets.
    public var catalog: ModelCatalog
    /// The account the computer takes for each provider when none is chosen.
    public var accounts: [String: String]

    public init(catalog: ModelCatalog, accounts: [String: String]) {
        self.catalog = catalog
        self.accounts = accounts
    }
}

/// What was chosen for a new Mono. What is `nil` is left to the computer.
public struct MonoSetup: Hashable, Sendable {
    public var model: String?
    public var harness: String?
    /// The effort and fast mode of `model`.
    public var settings: [String: String]
    public var account: String?
    public var access: String?

    public init(model: String? = nil, harness: String? = nil, settings: [String: String] = [:], account: String? = nil, access: String? = nil) {
        self.model = model
        self.harness = harness
        self.settings = settings
        self.account = account
        self.access = access
    }

    public var wantsFullAccess: Bool { access == "full-access" }
}

/// A Mono that was made, and what of its settings was not saved.
public struct MadeMono: Sendable {
    public var chat: ChatRef
    public var unsaved: String?

    public init(chat: ChatRef, unsaved: String? = nil) {
        self.chat = chat
        self.unsaved = unsaved
    }
}

/// The choices of New Mono before the Mono exists.
public struct NewMonoDraft: Hashable, Sendable {
    /// The access the computer gives every new Mono.
    public static let access = "auto"
    /// And the effort.
    static let effort = "low"

    public private(set) var catalog: ModelCatalog
    private let accounts: [String: String]
    private var account: String?

    public init(_ options: NewMonoOptions) {
        catalog = options.catalog
        accounts = options.accounts
    }

    public var hasModel: Bool { catalog.current != nil }

    public mutating func apply(_ change: SessionChange) {
        switch change {
        case .model(let id, let harness):
            let provider = catalog.current?.provider
            catalog.model = id
            catalog.harness = harness
            catalog.settings = [:]
            if let model = catalog.current, let key = model.effortKey, model.efforts.contains(where: { $0.id == Self.effort }) { catalog.settings[key] = Self.effort }
            // An account belongs to its provider.
            if catalog.current?.provider != provider || catalog.account == nil {
                account = nil
                catalog.account = catalog.current?.provider.flatMap { accounts[$0] }
            }
        case .setting(let key, let value): catalog.settings[key] = value
        case .access(let mode): catalog.access = mode
        case .account(let id):
            account = id
            catalog.account = id
        case .compactWindow: break
        }
    }

    public var setup: MonoSetup {
        MonoSetup(model: hasModel ? catalog.model : nil, harness: hasModel ? catalog.harness : nil, settings: hasModel ? catalog.settings : [:],
                  account: account, access: catalog.access == Self.access ? nil : catalog.access)
    }
}
