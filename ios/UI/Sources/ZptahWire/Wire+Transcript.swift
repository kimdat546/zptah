import Foundation
import ZptahUI

/// The turns of a conversation (web/app/src/features/transcript/turnItems.ts) and the documents and files a chat opens.
public extension Wire {
    /// The turns of a watch, in order. `speaker` is the Mono whose chat it is; a session has none.
    static func chat(turns: [Object], speaker: MonoSummary?, ref: ChatRef? = nil, now: Date, calendar: Calendar = .current) -> [ChatItem] {
        let ref = ref ?? speaker?.chat ?? ChatRef(.session, id: "", title: "")
        return turns.enumerated().flatMap { rows(of: $1, isLast: $0 == turns.count - 1, speaker: speaker, ref: ref, now: now, calendar: calendar) }
    }

    /// The rows of one turn. `isLast`: an error at its end is what stopped the conversation.
    static func rows(of turn: Object, isLast: Bool, speaker: MonoSummary?, ref: ChatRef, now: Date, calendar: Calendar = .current) -> [ChatItem] {
        guard let turnId = string(turn["id"]) else { return [] }
        var result: [ChatItem] = []
        if let at = date(turn["stampAt"]) { result.append(ChatItem(id: "\(turnId)/day", .day(day(at, now: now, calendar: calendar)))) }
        let items = objects(turn["items"])
        let header = items.first { string($0["type"]) == "header" }
        let live = header?["live"] as? Bool == true
        let entries = entries(of: items)
        let steps = entries.compactMap { entry -> WorkStepRow? in if case .phase(let step, _) = entry { step } else { nil } }
        // Only the last error of the last turn can stop the reader; older ones stay a line.
        let failed = isLast ? items.lastIndex { string($0["type"]) == "notice" && $0["error"] as? Bool == true } : nil

        for (index, item) in items.enumerated() {
            let itemId = string(item["id"]) ?? ""
            let id = "\(turnId)/\(itemId)#\(index)"
            let text = string(item["text"]) ?? ""
            switch string(item["type"]) {
            case "user":
                // The files belong to the message; one of files only has no words.
                let own = own(item, turnId: turnId)
                if !text.isEmpty || (own?.files ?? 0) > 0 { result.append(ChatItem(id: id, .user(text), own: own)) }
            case "header":
                if let speaker {
                    result.append(ChatItem(id: "\(id)/who", .speaker(name: speaker.name, look: speaker.look, time: date(item["startedAt"]).map { $0.formatted(date: .omitted, time: .shortened) } ?? "")))
                }
                if live {
                    let started = date(item["startedAt"])
                    let title = string(item["label"]) ?? started.map { "Working for \(Format.elapsed(milliseconds: now.timeIntervalSince($0) * 1000))" } ?? "Working…"
                    result.append(ChatItem(id: id, steps.isEmpty ? .work(title, running: true) : .live(LiveWork(title: title, steps: steps))))
                } else if failed == nil, let label = workLabel(item, steps: steps) {
                    result.append(ChatItem(id: id, .work(label, running: false, detail: activity(turn: turn, header: item, label: label, steps: steps, entries: entries, calendar: calendar))))
                }
            case "work":
                // With a header, its phases are part of the header's list.
                if header == nil, item["live"] as? Bool == true, let phase = objects(item["phases"]).last.flatMap({ string($0["title"]) }) { result.append(ChatItem(id: id, .work(phase, running: true))) }
            case "text":
                if !text.isEmpty { result.append(ChatItem(id: id, .text(text))) }
            case "notice":
                if text.isEmpty { continue }
                if index == failed {
                    if let elapsed = header.flatMap({ number($0["durationMs"]) }) ?? number(turn["durationMs"]) {
                        result.append(ChatItem(id: "\(id)/stopped", .stopped("Stopped after \(Format.elapsed(milliseconds: elapsed))")))
                    }
                    result.append(ChatItem(id: id, .failure(failure(text))))
                } else {
                    result.append(ChatItem(id: id, .notice(text, isError: item["error"] as? Bool == true)))
                }
            case "document":
                guard let documentId = string(item["documentId"]) else { continue }
                let title = string(item["title"]) ?? "Document"
                let byline = speaker.map { "Document by \($0.name)" }
                result.append(ChatItem(id: id, .document(DocumentCard(ref: DocumentRef(chat: ref, documentId: documentId, title: title, byline: byline), note: "Document"))))
            case "visual":
                let title = string(item["title"]) ?? "Visual"
                if let tree = visual(item["tree"]) {
                    result.append(ChatItem(id: id, .visual(VisualCard(turnId: turnId, itemId: itemId, documentId: string(item["documentId"]), tree: tree))))
                } else {
                    result.append(ChatItem(id: id, .notice("\(title). Open it on the computer.", isError: false)))
                }
            case "choices":
                let options = item["options"] as? [String] ?? []
                if !options.isEmpty { result.append(ChatItem(id: id, .choices(options, chosen: string(item["chosen"])))) }
            case "sessions":
                let sessions = objects(item["sessions"]).compactMap { json -> SessionCardNote? in
                    guard let sessionId = string(json["id"]), let title = string(json["title"]) else { return nil }
                    let state = ["working": "Working", "input": "Needs input", "draft": "Draft", "failed": "Failed", "stopped": "Stopped"][string(json["state"]) ?? ""] ?? "Done"
                    return SessionCardNote(chat: ChatRef(.session, id: sessionId, title: title), note: "Session started by \(speaker?.name ?? "a Mono") · \(state)")
                }
                if !sessions.isEmpty { result.append(ChatItem(id: id, .sessions(sessions))) }
            default:
                // A type a newer computer added: its words if it has some.
                if !text.isEmpty { result.append(ChatItem(id: id, .notice(text, isError: false))) }
            }
        }
        return result
    }

    /// The time, the Mono's reaction and the Chief of a message of the user's own.
    private static func own(_ item: Object, turnId: String) -> ChatItem.Own? {
        let relay = item["chiefRelay"] as? Object
        // As the web app reads it: all three, or no relay.
        let via = relay.flatMap { string($0["proposalId"]) != nil && string($0["instruction"]) != nil ? string($0["chiefName"]) : nil }
        let at = date(item["at"])
        let time = item["compact"] as? Bool == true ? nil : at?.formatted(date: .omitted, time: .shortened)
        let files = number(item["attachments"]).map { Int(max(0, min($0, 1000))) } ?? 0
        let own = ChatItem.Own(time: time, reaction: string(item["reaction"]).flatMap { $0.isEmpty ? nil : $0 }, via: via.flatMap { $0.isEmpty ? nil : $0 }, at: at, files: files, listed: listed(item, turnId: turnId, count: files))
        return own == ChatItem.Own() ? nil : own
    }

    /// `files` of a user message. A file is asked for by its place in this list, so one that does not fit the count, or
    /// has an entry without a name, is not used at all.
    private static func listed(_ item: Object, turnId: String, count: Int) -> ListedFiles? {
        guard count > 0, let itemId = string(item["id"]), !itemId.isEmpty, let json = item["files"] as? [Any], json.count == count else { return nil }
        let files = json.compactMap { entry -> ListedFiles.File? in
            guard let entry = entry as? Object, let name = string(entry["name"]), !name.isEmpty else { return nil }
            return .init(name: name, isPicture: string(entry["kind"]) == "image")
        }
        return files.count == count ? ListedFiles(turnId: turnId, itemId: itemId, files: files) : nil
    }

    /// The most a picture may be, before base64 (web/docs/features.md, `conversation.attachment`).
    static let maxPicture = 1024 * 1024

    /// The reply of `conversation.attachment`. The rows may have moved while it was on its way: a picture with another
    /// name than the one asked for is of another file.
    static func picture(_ json: Object, name: String) throws -> Data {
        guard string(json["name"]) == name else { throw PictureFailure.moved }
        guard string(json["mime"]) == "image/jpeg", string(json["encoding"]) == "base64", let text = string(json["data"]),
              text.utf8.count <= (maxPicture + 2) / 3 * 4, let data = Data(base64Encoded: text), data.count <= maxPicture,
              data.starts(with: [0xFF, 0xD8, 0xFF]) else { throw PictureFailure.unreadable }
        return data
    }

    /// An error of the computer, worded for the phone (web/app/src/features/transcript/sessionError.ts).
    static func failure(_ text: String) -> Failure {
        if text.range(of: #"\bremoved provider account\b"#, options: [.regularExpression, .caseInsensitive]) != nil {
            return Failure(title: "Account unavailable", message: "The account used for this conversation has been removed.", accountGone: true)
        }
        return Failure(message: text)
    }

    /// `metrics` of a finished turn.
    static func metrics(_ turn: Object) -> TurnMetrics? {
        guard let json = turn["metrics"] as? Object else { return nil }
        let count = { (key: String) in number(json[key]).map { Int($0) } }
        let result = TurnMetrics(
            durationMs: number(turn["durationMs"]), inputTokens: count("inputTokens"), outputTokens: count("outputTokens"),
            cacheReadTokens: count("cacheReadTokens"), cacheWriteTokens: count("cacheWriteTokens"),
            cacheHitPercent: number(json["cacheHitPercent"]), finishedAt: date(turn["completedAt"])
        )
        let empty = result.cacheHitPercent == nil && [result.inputTokens, result.outputTokens, result.cacheReadTokens, result.cacheWriteTokens].allSatisfy { ($0 ?? 0) == 0 }
        return empty ? nil : result
    }

    /// The reply of `mono.document`.
    static func document(_ json: Object) -> DocumentContent {
        let body = string(json["body"]) ?? string(json["text"]) ?? string(json["content"]) ?? ""
        let kind = string(json["kind"]) ?? ""
        let tree = visual(json["tree"])
        var notice: String?
        if tree == nil {
            if kind == "html" || kind == "visual" { notice = string(json["treeError"]) ?? "This is a visual document. Open it on the computer to see it." }
            else if body.isEmpty { notice = "Open this document on the computer to read it." }
        }
        // About 200 words a minute, and only for text long enough to say.
        let words = body.split(whereSeparator: \.isWhitespace).count
        return DocumentContent(markdown: body, tree: tree, notice: notice, readMinutes: words >= 100 ? max(1, Int((Double(words) / 200).rounded())) : nil)
    }

    /// A visual's component tree (crates/monocode-core/src/visual/model.rs). Data only; a part this build does not
    /// know is kept as unsupported, so the rest still shows.
    static func visual(_ value: Any?, depth: Int = 0) -> VisualNode? {
        guard let json = value as? Object, let kind = string(json["kind"]), depth < 12 else { return nil }
        let label = string(json["label"]) ?? ""
        let handler = string(json["handler"]) ?? ""
        let number = { (key: String, fallback: Double) in Wire.number(json[key]) ?? fallback }
        let strings = { (key: String) in json[key] as? [String] ?? [] }
        let children = { objects(json["children"]).prefix(200).compactMap { visual($0, depth: depth + 1) } }
        switch kind {
        case "column": return .group(.column, children())
        case "row": return .group(.row, children())
        case "card": return .group(.card, children())
        case "grid": return .group(.grid(columns: Int(min(max(number("columns", 1), 1), 12))), children())
        case "text": return .text(string(json["text"]) ?? "", size: string(json["size"]) ?? "body", color: string(json["color"]) ?? "ink")
        case "stat": return .stat(label: label, value: string(json["value"]) ?? "", detail: string(json["detail"]), delta: string(json["delta"]), color: string(json["color"]) ?? "ink")
        case "table": return .table(columns: strings("columns"), rows: (json["rows"] as? [[String]] ?? []).prefix(200).map { $0 })
        case "chart":
            let series = objects(json["series"]).map { VisualNode.Series(label: string($0["label"]) ?? "", values: ($0["values"] as? [NSNumber] ?? []).prefix(400).map(\.doubleValue), color: string($0["color"])) }
            return .chart(type: string(json["chart_type"]) ?? "bar", series: series, labels: strings("labels"), height: number("height", 160))
        case "gauge": return .gauge(label: label, value: number("value", 0), min: number("min", 0), max: number("max", 100), unit: string(json["unit"]))
        case "donut":
            let slices = objects(json["slices"]).map { VisualNode.Slice(label: string($0["label"]) ?? "", value: Wire.number($0["value"]) ?? 0, color: string($0["color"])) }
            return .donut(slices: slices, label: string(json["label"]), value: string(json["value"]))
        case "progress": return .progress(label: label, value: number("value", 0), max: number("max", 100), detail: string(json["detail"]))
        case "button": return .button(label: label, handler: handler, disabled: json["disabled"] as? Bool == true)
        case "toggle": return .toggle(label: label, value: json["value"] as? Bool == true, handler: handler)
        case "input": return .input(label: label, value: string(json["value"]) ?? "", placeholder: string(json["placeholder"]), handler: handler)
        case "select": return .select(label: label, options: strings("options"), selected: Int(number("selected", 0)), handler: handler)
        case "slider": return .slider(label: label, value: number("value", 0), min: number("min", 0), max: number("max", 100), step: number("step", 1), handler: handler, prefix: "")
        case "tabs": return .tabs(labels: strings("labels"), selected: Int(number("selected", 0)), handler: handler)
        case "flow":
            guard let graph = json["graph"] as? Object else { return .unsupported(kind) }
            let nodes = objects(graph["nodes"]).prefix(120).compactMap { node -> FlowGraph.Node? in
                guard let id = string(node["id"]) else { return nil }
                return FlowGraph.Node(id: id, label: string(node["label"]) ?? id, shape: string(node["kind"]) == "decision" ? .decision : .box, color: string(node["color"]))
            }
            let edges = objects(graph["edges"]).prefix(400).compactMap { edge -> FlowGraph.Edge? in
                guard let from = string(edge["from"]), let to = string(edge["to"]) else { return nil }
                return FlowGraph.Edge(from: from, to: to, label: string(edge["label"]), dashed: edge["dashed"] as? Bool == true)
            }
            var seen: Set<String> = []
            return .flow(FlowGraph(horizontal: ["LR", "RL"].contains(string(graph["direction"])), nodes: nodes.filter { seen.insert($0.id).inserted }, edges: edges), title: string(json["title"]))
        default: return .unsupported(kind)
        }
    }

    // MARK: -

    /// What a turn did, folded in the header or still in work items, as one list: its phases, and the agent's notes
    /// between them.
    private static func entries(of items: [Object]) -> [WorkEntry] {
        var entries: [WorkEntry] = []
        for item in items {
            let parts: [Object] = switch string(item["type"]) {
            case "header": objects(item["entries"])
            case "work": objects(item["phases"])
            default: []
            }
            for part in parts {
                let id = "\(entries.count)/\(string(part["id"]) ?? "")"
                if string(part["type"]) == "prose" {
                    if let text = string(part["text"]), !text.isEmpty { entries.append(.note(id: id, text: text)) }
                    continue
                }
                let kind: WorkStepRow.Kind = switch string(part["kind"]) {
                case "research": .read
                case "edit": .edit
                case "run": .run
                case "agent": .agent
                default: .other
                }
                let calls = objects(part["steps"]).enumerated().compactMap { index, call -> WorkStepRow? in
                    guard let label = string(call["label"]), !label.isEmpty else { return nil }
                    return WorkStepRow(id: "\(id)/\(index)", kind: kind, label: label, failed: call["failed"] as? Bool == true)
                }
                guard let title = string(part["title"]) ?? calls.last?.label, !title.isEmpty else { continue }
                let failed = objects(part["steps"]).contains { $0["failed"] as? Bool == true }
                entries.append(.phase(WorkStepRow(id: id, kind: kind, label: title, failed: failed), calls: calls))
            }
        }
        return entries
    }

    private static func callCount(_ header: Object) -> Int {
        objects(header["entries"]).reduce(0) { $0 + objects($1["steps"]).count }
    }

    private static func workLabel(_ header: Object, steps: [WorkStepRow]) -> String? {
        let calls = callCount(header)
        let count = calls > 0 ? calls : steps.count
        let elapsed = number(header["durationMs"]).map { "Worked for \(Format.elapsed(milliseconds: $0))" }
        let parts = [elapsed, count > 0 ? "\(count) step\(count == 1 ? "" : "s")" : nil].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private static func activity(turn: Object, header: Object, label: String, steps: [WorkStepRow], entries: [WorkEntry], calendar: Calendar) -> ActivityDetail? {
        let metrics = metrics(turn)
        if entries.isEmpty, metrics == nil { return nil }
        var subtitle = date(header["startedAt"]).map { "Turn of \($0.formatted(date: .omitted, time: .shortened))" } ?? "One turn"
        if !steps.isEmpty { subtitle += " · \(steps.count) step\(steps.count == 1 ? "" : "s")" }
        let headline = label.components(separatedBy: " · ").first ?? label
        return ActivityDetail(subtitle: subtitle, headline: headline, steps: steps, entries: entries, metrics: metrics)
    }
}
