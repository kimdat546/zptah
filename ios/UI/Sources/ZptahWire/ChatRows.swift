import Foundation
import ZptahUI

/// The rows of one chat, made anew only for the turns that changed: a frame of a live answer touches one turn of many.
/// Not safe for several threads at once; its owner uses it on one queue.
public final class ChatRows {
    /// Everything besides the turn itself that its rows depend on.
    private struct Context: Equatable {
        var name: String?
        var look: MonoLook?
        var ref: ChatRef
        /// "Today" and "Yesterday" are counted from here.
        var day: Date
        var calendar: Calendar
    }

    private struct Made {
        let turn: NSDictionary
        let isLast: Bool
        let rows: [ChatItem]
    }

    private var context: Context?
    private var made: [String: Made] = [:]
    /// How many turns were read, for the tests.
    private(set) var reads = 0

    public init() {}

    /// The same as `Wire.chat`.
    public func rows(_ turns: [Wire.Object], speaker: MonoSummary?, ref: ChatRef, now: Date, calendar: Calendar = .current) -> [ChatItem] {
        let context = Context(name: speaker?.name, look: speaker?.look, ref: ref, day: calendar.startOfDay(for: now), calendar: calendar)
        if context != self.context { made = [:] }
        self.context = context
        var next: [String: Made] = [:]
        var result: [ChatItem] = []
        for (index, turn) in turns.enumerated() {
            guard let id = Wire.string(turn["id"]) else { continue }
            let isLast = index == turns.count - 1
            let source = turn as NSDictionary
            if let known = made[id], known.isLast == isLast, known.turn.isEqual(source) {
                next[id] = known
                result += known.rows
                continue
            }
            reads += 1
            let rows = Wire.rows(of: turn, isLast: isLast, speaker: speaker, ref: ref, now: now, calendar: calendar)
            // A turn that runs says for how long, so it is read each time.
            if !Wire.isLive(turn) { next[id] = Made(turn: source, isLast: isLast, rows: rows) }
            result += rows
        }
        made = next
        return result
    }
}

extension Wire {
    static func isLive(_ turn: Object) -> Bool { objects(turn["items"]).contains { $0["live"] as? Bool == true } }
}
