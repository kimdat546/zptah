import Foundation
import ZptahUI
import ZptahWire

/// Part 3.4 over the link: earlier turns, documents, files and visuals.
extension LinkBackend: TranscriptBackend {
    /// The most of a file the phone takes. Larger ones stay on the computer.
    private static let maxFile = 8 * 1024 * 1024

    func loadOlder(_ chat: ChatStore, ready: () async -> Void) async {
        guard let link = chats[chat.id]?.link, let first = link.earlier.first ?? link.turns.first?.id else { return }
        do {
            let reply = try await model.request("conversation.older", ["conversationId": link.target.conversationId, "before": first, "limit": 20])
            let turns = reply["turns"] as? [[String: Any]] ?? []
            await link.reader.prepare(turns, speaker: speaker(of: chat), ref: chat.ref)
            await ready()
            link.earlier.add(turns, before: first, more: reply["older"] as? Bool == true)
            await showNow(chat)
        } catch {
            chat.olderFailed = true
        }
    }

    func document(_ ref: DocumentRef) async throws -> DocumentContent {
        Wire.document(try await model.request("mono.document", ["documentId": ref.documentId]))
    }

    func file(_ ref: FileRef, asset: String?) async throws -> FileContent {
        let target = ChatTarget(kind: ref.chat.kind == .mono ? "mono" : "session", id: ref.chat.id, title: ref.chat.title)
        var params: [String: Any] = ["conversationId": target.conversationId, "path": ref.path]
        if let asset { params["asset"] = asset }
        if let offered = model.desktopState["capabilities"] as? [String], !offered.contains(where: { $0.hasPrefix("mentionedFiles") }) { throw FileFailure.notOffered }
        var data = Data()
        var offset = 0
        while true {
            params["offset"] = offset
            let reply: [String: Any]
            do {
                reply = try await model.request("chat.mentionedFile", params)
            } catch LinkError.Desktop(let message, let code, _) {
                throw FileFailure.mentioned(code: code ?? "", message: message)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                throw FileFailure.offline
            }
            let size = (reply["size"] as? NSNumber)?.intValue ?? 0
            if size > Self.maxFile { throw FileFailure.tooLarge(megabytes: Self.maxFile >> 20) }
            let part = reply["data"] as? String ?? ""
            switch reply["encoding"] as? String {
            case "base64": data.append(Data(base64Encoded: part) ?? Data())
            case "utf8": data.append(Data(part.utf8))
            default: throw FileFailure.binary
            }
            if data.count > Self.maxFile { throw FileFailure.tooLarge(megabytes: Self.maxFile >> 20) }
            guard let next = (reply["nextOffset"] as? NSNumber)?.intValue, next > offset else {
                let kind: FileContent.Kind = switch reply["kind"] as? String {
                case "image": .image
                case "html": .html
                case "markdown": .markdown
                case "text": .text
                default: .binary
                }
                return FileContent(kind: kind, data: data, size: size, assets: reply["assets"] as? [String] ?? [])
            }
            offset = next
        }
    }

    func picture(_ ask: PictureAsk, maxSide: Int) async throws -> Data {
        // The ids are of this computer: never asked of the one opened after it.
        guard model.currentDesktop?.id == desktopId, model.confirmed else { throw PictureFailure.offline }
        let target = ChatTarget(kind: ask.chat.kind == .mono ? "mono" : "session", id: ask.chat.id, title: ask.chat.title)
        let reply: [String: Any]
        do {
            reply = try await model.request("conversation.attachment", [
                "conversationId": target.conversationId, "turnId": ask.turnId, "itemId": ask.itemId, "index": ask.index, "maxSide": maxSide,
            ])
        } catch LinkError.Desktop(let message, let code, _) {
            if code == nil, CommandIds.isNotAnswered(message) { throw PictureFailure.noAnswer }
            throw PictureFailure.from(code: code, message: message)
        } catch {
            throw PictureFailure.offline
        }
        return try Wire.picture(reply, name: ask.name)
    }

    func dispatch(_ handler: String, _ value: VisualValue, on visual: VisualCard, in chat: ChatStore) async throws {
        guard let open = chats[chat.id], let documentId = visual.documentId else { throw BackendError("Use this one on the computer") }
        let wire: Any = switch value {
        case .none: NSNull()
        case .bool(let on): on
        case .number(let number): number
        case .text(let text): text
        }
        do {
            let reply = try await model.request("visual.dispatch", [
                "conversationId": open.link.target.conversationId, "turnId": visual.turnId, "itemId": visual.itemId,
                "documentId": documentId, "handler": handler, "value": wire,
            ])
            guard let tree = Wire.visual(reply["tree"]) else { return }
            if let at = chat.items.firstIndex(where: { if case .visual(let card) = $0.content { card.itemId == visual.itemId && card.turnId == visual.turnId } else { false } }) {
                var card = visual
                card.tree = tree
                // Kept until the computer sends the turn again.
                chat.items[at] = ChatItem(id: chat.items[at].id, .visual(card))
            }
        } catch {
            if case LinkError.Desktop(_, let code, _) = error, code == "rate_limited" || code == "busy" {
                chat.throttled = true
                return
            }
            throw error
        }
    }
}
