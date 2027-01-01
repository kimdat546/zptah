import Foundation

/// The name of a Mono as the computer keeps it: trimmed, then cut at 40 Unicode scalars without a word
/// (`Mono::normalize` in monocode-core). The phone says so instead, and saves only what fits.
public enum MonoName {
    public static let limit = 40

    public static func trimmed(_ name: String) -> String {
        var scalars = Substring(name).unicodeScalars
        while scalars.first?.properties.isWhitespace == true { scalars.removeFirst() }
        while scalars.last?.properties.isWhitespace == true { scalars.removeLast() }
        return String(Substring(scalars))
    }

    public static func length(_ name: String) -> Int { trimmed(name).unicodeScalars.count }

    public static func canSave(_ name: String) -> Bool { (1...limit).contains(length(name)) }

    /// What to say under a name that is too long.
    public static func tooLong(_ name: String) -> String? {
        let length = length(name)
        return length > limit ? "Too long: \(length) of \(limit) characters. Shorten it to save." : nil
    }
}

// What the Mono pages of part 3.6 show (S39 to S52, S165 to S168). A missing value stays `nil`: the page leaves its
// row out instead of showing a guess.

public struct MonoDetails: Hashable, Sendable {
    public struct Stat: Hashable, Sendable {
        public var value: String
        public var label: String
        public init(_ value: String, _ label: String) {
            self.value = value
            self.label = label
        }
    }

    public struct Habit: Identifiable, Hashable, Sendable {
        public struct Run: Identifiable, Hashable, Sendable {
            public var id: String
            public var title: String
            public var note: String
            public var failed: Bool
            public var duration: String
            public init(id: String, title: String, note: String, failed: Bool, duration: String) {
                self.id = id
                self.title = title
                self.note = note
                self.failed = failed
                self.duration = duration
            }
        }

        public var id: String
        public var name: String
        /// "Every weekday at 9:00"
        public var subtitle: String
        /// "Weekdays, 9:00", on the habit's own page.
        public var schedule: String
        /// "Next 9:00" or "Paused".
        public var value: String?
        public var paused = false
        public var running = false
        public var nextRun: String?
        public var lastRun: String?
        public var instructions: String
        public var runs: [Run] = []

        public init(id: String, name: String, subtitle: String, schedule: String, value: String? = nil, instructions: String = "") {
            self.id = id
            self.name = name
            self.subtitle = subtitle
            self.schedule = schedule
            self.value = value
            self.instructions = instructions
        }
    }

    public struct Document: Identifiable, Hashable, Sendable {
        public var id: String
        public var title: String
        public var note: String
        public var isVisual: Bool
        public init(id: String, title: String, note: String, isVisual: Bool) {
            self.id = id
            self.title = title
            self.note = note
            self.isVisual = isVisual
        }
    }

    public struct Action: Identifiable, Hashable, Sendable {
        public var id: String
        public var name: String
        public var note: String
        public init(id: String, name: String, note: String) {
            self.id = id
            self.name = name
            self.note = note
        }
    }

    /// The line under the name.
    public var about: String = ""
    public var working = false
    public var needsYou = false
    /// "Out of usage until 21:02", while the Mono's account is out of usage.
    public var pausedLine: String?
    /// "Sonnet 5.6"
    public var model: String?
    public var stats: [Stat] = []
    public var openTasks: Int?
    public var tasksNeedingYou = 0
    public var sessionsNote: String?
    public var actions: [Action] = []
    /// Day by day from a Sunday, 0 to 4.
    public var contributions: [Int] = []
    public var streak = 0
    public var habits: [Habit] = []
    public var documents: [Document] = []
    public var factCount: Int?
    public var playbookNote: String?

    // Edit Mono.
    public var heartbeatMinutes: Int?
    public var heartbeatIntervals: [Int] = [15, 30, 60, 120]
    public var acceptsPeerMessages: Bool?
    public var hardRules: [HardRule] = []
    public var projectIds: [String] = []
    /// "Act for me", "Off".
    public var browserLabel: String?
    public var subsessionsModel: String?
    /// What Reset conversation can delete too, such as "Claude Code".
    public var resetFilesLabel: String?

    public struct HardRule: Identifiable, Hashable, Sendable {
        public var id: String
        public var title: String
        public var note: String
        public init(id: String, title: String, note: String) {
            self.id = id
            self.title = title
            self.note = note
        }
    }

    public init() {}
}

public enum MonoFile: String, CaseIterable, Hashable, Sendable {
    case soul, memory, playbook
    public var title: String { rawValue.capitalized }
}

/// One line of MEMORY.md as the desktop writes it: `- DAY · MARK fact · why … · type … · until DAY`.
public struct MemoryFact: Identifiable, Hashable, Sendable {
    public enum Confidence: Hashable, Sendable { case confirmed, unverified, disputed }
    public var id: Int
    public var text: String
    public var confidence: Confidence?
    /// "Decision · Dec 12"
    public var meta: String

    public init(id: Int, text: String, confidence: Confidence?, meta: String) {
        self.id = id
        self.text = text
        self.confidence = confidence
        self.meta = meta
    }

    /// The facts of the file. Headings, free text and struck lines are not facts.
    public static func parse(_ markdown: String) -> [MemoryFact] {
        var facts: [MemoryFact] = []
        for (number, raw) in markdown.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            var line = raw.trimmingCharacters(in: .whitespaces)
            guard line.hasPrefix("- "), !line.hasPrefix("- ~~") else { continue }
            line.removeFirst(2)
            var parts = line.components(separatedBy: " · ")
            var day: String?
            if parts.count > 1, let short = shortDay(parts[0]) {
                day = short
                parts.removeFirst()
            }
            var text = parts.removeFirst()
            var confidence: Confidence?
            for (mark, value) in [("✔", Confidence.confirmed), ("?", .unverified), ("⚠", .disputed)] where text.hasPrefix(mark + " ") {
                confidence = value
                text = String(text.dropFirst(mark.count + 1))
            }
            var kind: String?
            for part in parts {
                if part.hasPrefix("type ") { kind = String(part.dropFirst(5)).capitalized }
                else if !["why ", "how ", "source ", "until "].contains(where: part.hasPrefix) { text += " · " + part }
            }
            guard !text.isEmpty else { continue }
            facts.append(MemoryFact(id: number, text: text, confidence: confidence, meta: [kind, day].compactMap { $0 }.joined(separator: " · ")))
        }
        return facts
    }

    /// "Dec 12" for "2026-12-12"; `nil` for anything else.
    private static func shortDay(_ text: String) -> String? {
        let parts = text.split(separator: "-")
        guard text.count == 10, parts.count == 3, let month = Int(parts[1]), let day = Int(parts[2]), (1...12).contains(month) else { return nil }
        return "\(["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"][month - 1]) \(day)"
    }
}

public struct MonoTask: Identifiable, Hashable, Sendable {
    public enum Lane: Int, CaseIterable, Sendable {
        case needsYou, doing, waiting, todo, closed
        public var title: String { ["Waiting for your decision", "In progress", "Waiting", "To do", "Closed"][rawValue] }
    }
    public enum Priority: String, CaseIterable, Sendable {
        case low, normal, high
        public var label: String { rawValue.capitalized }
    }
    public struct Note: Hashable, Sendable {
        /// "Mono · 9:40"
        public var byline: String
        public var body: String
        public init(byline: String, body: String) {
            self.byline = byline
            self.body = body
        }
    }

    public var id: String
    public var title: String
    public var lane: Lane
    public var priority: Priority
    /// The line under the title.
    public var line: String
    /// What the task is about, in words. The desktop does not send it to a phone yet.
    public var about: String?
    public var notes: [Note]

    public init(id: String, title: String, lane: Lane, priority: Priority = .normal, line: String, notes: [Note] = []) {
        self.id = id
        self.title = title
        self.lane = lane
        self.priority = priority
        self.line = line
        self.notes = notes
    }
}

public struct MonoBoard: Hashable, Sendable {
    public var tasks: [MonoTask]
    public var open: Int
    public var closed: Int
    public init(tasks: [MonoTask], open: Int, closed: Int) {
        self.tasks = tasks
        self.open = open
        self.closed = closed
    }
}

public enum MonoTaskChange: Hashable, Sendable {
    case done, reopen, delete
    case priority(MonoTask.Priority)
    case note(String)
}

public struct MonoLogEntry: Identifiable, Hashable, Sendable {
    public enum Tone: Hashable, Sendable { case done, plain, bad }
    public var id: Int
    /// "Today", "Yesterday", "12 Dec"
    public var day: String
    public var what: String
    public var why: String?
    /// "No approval needed · 9:41"
    public var meta: String
    public var outcome: String
    public var tone: Tone
    public init(id: Int, day: String, what: String, why: String?, meta: String, outcome: String, tone: Tone) {
        self.id = id
        self.day = day
        self.what = what
        self.why = why
        self.meta = meta
        self.outcome = outcome
        self.tone = tone
    }
}

public struct MonoLogChoice: Identifiable, Hashable, Sendable {
    public var id: String
    public var label: String
    public init(id: String, label: String) {
        self.id = id
        self.label = label
    }
}

public struct MonoLogPage: Hashable, Sendable {
    public var entries: [MonoLogEntry]
    public var more: Bool
    public var classes: [MonoLogChoice]
    public var outcomes: [MonoLogChoice]
    public init(entries: [MonoLogEntry], more: Bool, classes: [MonoLogChoice], outcomes: [MonoLogChoice]) {
        self.entries = entries
        self.more = more
        self.classes = classes
        self.outcomes = outcomes
    }
}

public enum BrowserTrust: String, CaseIterable, Comparable, Sendable {
    case readOnly = "read-only", act, fullAuto = "full-auto"
    public var label: String {
        switch self {
        case .readOnly: "Read only"
        case .act: "Act for me"
        case .fullAuto: "Full auto"
        }
    }
    public var note: String {
        switch self {
        case .readOnly: "Reads and navigates, never clicks"
        case .act: "Asks before risky steps"
        case .fullAuto: "Payments and banking still ask"
        }
    }
    private var rank: Int { Self.allCases.firstIndex(of: self) ?? 0 }
    public static func < (a: Self, b: Self) -> Bool { a.rank < b.rank }
}

public struct MonoBrowser: Hashable, Sendable {
    public struct Profile: Identifiable, Hashable, Sendable {
        public var id: String
        public var name: String
        public var note: String
        public init(id: String, name: String, note: String = "") {
            self.id = id
            self.name = name
            self.note = note
        }
    }
    public struct Step: Hashable, Sendable {
        public var icon: String
        public var text: String
        public var time: String
        public init(icon: String, text: String, time: String) {
            self.icon = icon
            self.text = text
            self.time = time
        }
    }

    public var enabled: Bool
    /// The default profile.
    public var profileId: String
    public var profileName: String
    /// Every profile the Mono may use, the default first (capability `monoBrowserProfiles`). `nil` on a computer that
    /// knows only one.
    public var allowedProfileIds: [String]?
    public var trust: BrowserTrust
    public var blocked: [String]
    public var allowed: [String]
    public var profiles: [Profile]
    public var activity: [Step]
    /// The desktop's words before Full auto.
    public var fullAutoWarning: String
    /// Whether the desktop takes a raise from this device, with a passkey.
    public var setupAllowed: Bool

    public init(enabled: Bool, profileId: String = "", profileName: String = "", allowedProfileIds: [String]? = nil, trust: BrowserTrust = .readOnly, blocked: [String] = [], allowed: [String] = [], profiles: [Profile] = [], activity: [Step] = [], fullAutoWarning: String = "", setupAllowed: Bool = true) {
        self.enabled = enabled
        self.profileId = profileId
        self.profileName = profileName
        self.allowedProfileIds = allowedProfileIds
        self.trust = trust
        self.blocked = blocked
        self.allowed = allowed
        self.profiles = profiles
        self.activity = activity
        self.fullAutoWarning = fullAutoWarning
        self.setupAllowed = setupAllowed
    }

    /// Allowed profiles the computer no longer lists.
    public var missingProfileIds: [String] {
        (allowedProfileIds ?? []).filter { id in !profiles.contains { $0.id == id } }
    }

    public func profileName(of id: String) -> String {
        profiles.first { $0.id == id }?.name ?? (id == profileId && !profileName.isEmpty ? profileName : "Missing profile")
    }

    /// The profiles the default can pass to when it is unticked: those still ticked that the computer lists.
    public var otherDefaults: [Profile] {
        profiles.filter { $0.id != profileId && allowedProfileIds?.contains($0.id) == true }
    }
}

/// A change to a Mono's browser. Only those that take something away need no passkey.
public enum MonoBrowserChange: Hashable, Sendable {
    case enabled(Bool)
    /// Turns the browser on with this profile, as one change.
    case turnOn(profile: String)
    /// Chooses the profile; where several may be allowed, makes it the default and keeps the others.
    case profile(String)
    /// Lets the Mono use one more profile.
    case allowProfile(String)
    /// Takes a profile off the Mono. Taking the default off names the one that takes its place.
    case removeProfile(String, newDefault: String?)
    case trust(BrowserTrust)
    case block(String), unblock(String)
    case allow(String), disallow(String)

    /// Whether the desktop asks for a passkey before this change (web/protocol, `mono.browserUpdate`).
    public func raises(_ browser: MonoBrowser) -> Bool {
        switch self {
        case .enabled(let on): on
        case .profile, .turnOn: true
        case .allowProfile(let id): browser.allowedProfileIds?.contains(id) != true
        // The default passing to another is choosing a profile.
        case .removeProfile(let id, _): id == browser.profileId
        case .trust(let trust): trust > browser.trust
        case .block: false
        case .unblock: true
        // Adding to an empty list narrows "any site" to one; adding to a list widens it.
        case .allow: !browser.allowed.isEmpty
        // Taking the last one off widens to any site.
        case .disallow: browser.allowed.count <= 1
        }
    }
}

/// What `mono.update` may change from a phone.
public enum MonoChange: Hashable, Sendable {
    case name(String)
    case look(MonoLook)
    case heartbeat(Int)
    case acceptsPeerMessages(Bool)
    case subsessions(harness: String, model: String)
    case subsessionsInherit
    case addProject(String), removeProject(String)
}
