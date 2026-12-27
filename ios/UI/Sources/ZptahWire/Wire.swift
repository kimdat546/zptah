import SwiftUI
import ZptahUI

/// Turns the JSON of the computer (web/protocol) into what the screens show. Pure, so the tests run without a link.
/// A field that is missing or unknown is left out; nothing is guessed.
public enum Wire {
    public typealias Object = [String: Any]

    public struct Workspace {
        public var monos: [MonoSummary] = []
        public var sessions: [SessionSummary] = []
        /// Those of the same list that a Mono started.
        public var listedMonoSessions: [SessionSummary] = []
        /// Those a Mono started and the list leaves out. `nil` when the computer did not say, which is not none.
        public var monoSessions: [SessionSummary]?
        public var folders: [SessionFolder] = []
        public var inbox: [InboxItem] = []
        public var projects: [ProjectSummary] = []
        /// `nil` when the Chief is off, or this phone sees only some of the projects.
        public var chief: MonoSummary?
    }

    /// `workspace.list`
    public static func workspace(_ json: Object, now: Date = Date(), calendar: Calendar = .current) -> Workspace {
        var result = Workspace()
        let projects = Dictionary(objects(json["projects"]).compactMap { project in string(project["id"]).map { ($0, string(project["name"]) ?? "") } }, uniquingKeysWith: { first, _ in first })

        result.projects = objects(json["projects"]).compactMap { project in
            string(project["id"]).map { ProjectSummary(id: $0, name: string(project["name"]) ?? "", branch: string(project["branch"])) }
        }

        result.chief = chief(json["chief"] as? Object, now: now, calendar: calendar)
        for json in objects(json["monos"]) {
            guard let id = string(json["id"]), let name = string(json["name"]) else { continue }
            let status = string(json["status"])
            let unread = number(json["unread"]).map { Int($0) } ?? 0
            let wait = monoWait(json)
            let activity: MonoSummary.Activity = wait?.needsUser == true ? .needsYou : status == "working" ? .working : unread > 0 ? .unread(unread) : .idle
            let paused = usageLine(wait, now: now, calendar: calendar)
            let last = string(json["lastMessage"]).map { PlainPreview.line($0) }.flatMap { $0.isEmpty ? nil : $0 }
            let mono = MonoSummary(id: id, name: name, look: look(json), line: paused ?? (status == "working" ? "Working…" : last ?? "No messages yet"), activity: activity, at: date(json["lastActiveAt"]), wait: wait)
            result.monos.append(mono)
            if activity == .needsYou {
                let (kind, words): (InboxItem.Waiting.Kind, String) = switch wait {
                case .approval: (.approval, "Approval")
                case .question: (.question, "Question")
                case .browser: (.other, "Its browser needs you")
                case .usageLimit: (.other, paused ?? "Out of usage")
                case .unknown, nil: (.other, "Needs you")
                }
                result.inbox.append(.waiting(.init(kind: kind, chat: mono.chat, title: name, subtitle: words, at: mono.at)))
            }
        }
        for json in objects(json["sessions"]) {
            guard let session = session(json, projects: projects) else { continue }
            let title = session.title
            if let waiting = string(json["waiting"]) {
                let isQuestion = waiting == "question"
                result.inbox.append(.waiting(.init(kind: isQuestion ? .question : .approval, chat: session.chat, title: title, subtitle: [session.project, isQuestion ? "Question" : "Approval"].filter { !$0.isEmpty }.joined(separator: " · "), at: date(json["updatedAt"]))))
            }
            // What a Mono started belongs to that Mono; the list shows the user's own sessions.
            if json["monoId"] == nil || json["monoId"] is NSNull { result.sessions.append(session) } else { result.listedMonoSessions.append(session) }
        }
        if let cards = json["monoSessions"] as? [Object] {
            var seen = Set((result.sessions + result.listedMonoSessions).map(\.id))
            result.monoSessions = cards.compactMap { session($0, projects: projects) }.filter { seen.insert($0.id).inserted }
        }
        result.folders = objects(json["folders"]).compactMap { json in
            guard let id = string(json["id"]), let name = string(json["name"]) else { return nil }
            return SessionFolder(id: id, name: name, sessionIds: json["sessionIds"] as? [String] ?? [], projectId: string(json["projectId"]) ?? "")
        }
        return result
    }

    /// Why a Mono, or the Chief, needs its user; `nil` when the computer says it does not. `needsYou` is what a newer
    /// computer adds, or what this phone found by reading the chat.
    public static func monoWait(_ json: Object) -> MonoWait? {
        guard string(json["status"]) == "needs-you" || string(json["state"]) == "needs-you" else { return nil }
        guard let why = json["needsYou"] as? Object else { return .unknown }
        return switch string(why["reason"]) {
        case "approval": .approval
        case "question": .question
        case "browser": .browser
        case "usageLimit": .usageLimit(resetsAt: date(why["resetsAt"]), resumes: why["resumeAtReset"] as? Bool == true)
        default: .unknown
        }
    }

    static func usageLine(_ wait: MonoWait?, now: Date, calendar: Calendar) -> String? {
        guard case .usageLimit(let resetsAt, _) = wait else { return nil }
        return Format.outOfUsage(resetsAt, now: now, calendar: calendar)
    }

    /// One session card. `projects` names them by id.
    static func session(_ json: Object, projects: [String: String]) -> SessionSummary? {
        guard let id = string(json["id"]) else { return nil }
        let target = (json["target"] as? Object).flatMap { string($0["kind"]) }
        let cloud = target == "codespace" || target == "sandbox" ? target : nil
        var session = SessionSummary(
            id: id, title: title(json["title"]) ?? "Session",
            project: string(json["projectId"]).flatMap { projects[$0] } ?? "",
            place: cloud != nil ? "cloud" : string(json["branch"]) ?? "",
            // The computer does not say whether a quiet session finished or failed.
            status: string(json["waiting"]) != nil ? .needsYou : json["busy"] as? Bool == true ? .working : .idle,
            at: date(json["updatedAt"]) ?? .distantPast,
            context: context(json)
        )
        session.projectId = string(json["projectId"]) ?? ""
        session.branch = string(json["branch"]) ?? ""
        session.worktreePath = string(json["worktreePath"])
        session.agent = string(json["harness"])
        session.monoId = string(json["monoId"])
        session.cloudKind = cloud
        return session
    }

    /// `#rrggbb` and a mascot name; an older computer sends neither, and gets the first ones.
    public static func look(_ json: Object) -> MonoLook {
        MonoLook(string(json["mascot"]).flatMap(Mascot.init) ?? .ghost, string(json["color"]).flatMap { Color(hexString: $0) } ?? MonoLook.blue)
    }

    static func day(_ date: Date, now: Date, calendar: Calendar) -> String {
        if calendar.isDate(date, inSameDayAs: now) { return "Today" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) { return "Yesterday" }
        return date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
    }

    /// A title as words: until the computer has named a session it can be the start of its first message.
    public static func title(_ value: Any?) -> String? {
        string(value).map { raw in
            let words = PlainPreview.line(raw)
            return words.isEmpty ? raw : words
        }
    }

    static func objects(_ value: Any?) -> [Object] { value as? [Object] ?? [] }
    /// Copied out of the JSON: a text that still belongs to it is compared and read one character at a time.
    static func string(_ value: Any?) -> String? {
        guard var text = value as? String else { return nil }
        text.makeContiguousUTF8()
        return text
    }
    static func number(_ value: Any?) -> Double? { (value as? NSNumber)?.doubleValue }
    /// Times are milliseconds since 1970.
    static func date(_ value: Any?) -> Date? { number(value).flatMap { $0 > 0 ? Date(timeIntervalSince1970: $0 / 1000) : nil } }
}
