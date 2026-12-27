import Foundation

/// Why the Monos that need their user need them, for a computer that does not say: its list only says "needs-you".
/// What one read of the chat and of its browser cards tells is put into the list as `needsYou`, the field a newer
/// computer sends, so everything after reads one thing. A Mono's own agent approvals and browser notices are not
/// sent to a phone: for those nothing is added.
struct MonoReasons {
    typealias Object = [String: Any]

    private struct Read {
        var lastActiveAt: Double
        var at: Date
        var why: Object?
    }

    private var reads: [String: Read] = [:]
    /// A reason can change while the Mono keeps needing you and its chat does not move.
    static let keeps: TimeInterval = 60

    /// The Monos of `list` to read now. One that needs nobody any more is forgotten.
    mutating func due(_ list: Object, now: Date) -> [String] {
        let waiting = Self.unexplained(list)
        reads = reads.filter { read in waiting.contains { $0.id == read.key } }
        return waiting.filter { mono in
            guard let read = reads[mono.id], read.lastActiveAt == mono.lastActiveAt, now.timeIntervalSince(read.at) < Self.keeps else { return true }
            // The reset has passed, so what was read is no longer true.
            guard let resets = read.why?["resetsAt"] as? NSNumber else { return false }
            return resets.doubleValue / 1000 <= now.timeIntervalSince1970 && read.at.timeIntervalSince1970 < resets.doubleValue / 1000
        }.map(\.id)
    }

    mutating func store(_ why: Object?, for mono: String, in list: Object, now: Date) {
        guard let found = Self.unexplained(list).first(where: { $0.id == mono }) else { return }
        reads[mono] = Read(lastActiveAt: found.lastActiveAt, at: now, why: why)
    }

    /// After something was done about it from this phone.
    mutating func forget(_ mono: String) { reads[mono] = nil }

    /// The list with what is known added.
    func explain(_ list: Object) -> Object {
        guard let monos = list["monos"] as? [Object], !reads.isEmpty else { return list }
        var list = list
        list["monos"] = monos.map { mono in
            guard mono["needsYou"] == nil, mono["status"] as? String == "needs-you", let id = mono["id"] as? String, let why = reads[id]?.why else { return mono }
            var mono = mono
            mono["needsYou"] = why
            return mono
        }
        return list
    }

    private static func unexplained(_ list: Object) -> [(id: String, lastActiveAt: Double)] {
        (list["monos"] as? [Object] ?? []).compactMap { mono in
            guard mono["needsYou"] == nil, mono["status"] as? String == "needs-you", let id = mono["id"] as? String else { return nil }
            return (id, (mono["lastActiveAt"] as? NSNumber)?.doubleValue ?? 0)
        }
    }

    /// What a `conversation.read` of the Mono and its browser cards say. A question or a card comes before the limit:
    /// it asks something of the person.
    static func reason(conversation: Object, cards: Object?) -> Object? {
        if conversation["question"] is Object { return ["reason": "question"] }
        if (conversation["approvals"] as? [Object])?.isEmpty == false { return ["reason": "approval"] }
        if (cards?["cards"] as? [Object])?.isEmpty == false { return ["reason": "browser"] }
        guard let limit = conversation["usageLimit"] as? Object else { return nil }
        var why: Object = ["reason": "usageLimit", "resumeAtReset": limit["resumeAtReset"] as? Bool == true]
        if let resets = limit["resetsAt"] as? NSNumber { why["resetsAt"] = resets }
        return why
    }
}
