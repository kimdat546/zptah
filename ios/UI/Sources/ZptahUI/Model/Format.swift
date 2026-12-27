import Foundation

/// Short texts the screens share.
public enum Format {
    /// "now", "4m", "2h", "3d", then the date.
    public static func age(_ date: Date, now: Date) -> String {
        let seconds = max(0, now.timeIntervalSince(date))
        switch seconds {
        case ..<60: return "now"
        case ..<3600: return "\(Int(seconds / 60))m"
        case ..<86_400: return "\(Int(seconds / 3600))h"
        case ..<604_800: return "\(Int(seconds / 86_400))d"
        default: return date.formatted(.dateTime.day().month(.abbreviated))
        }
    }

    /// "just now", "1 min ago", "2 h ago", then the date.
    static func ago(_ date: Date, now: Date) -> String {
        let seconds = max(0, now.timeIntervalSince(date))
        switch seconds {
        case ..<60: return "just now"
        case ..<3600: return "\(Int(seconds / 60)) min ago"
        case ..<86_400: return "\(Int(seconds / 3600)) h ago"
        default: return date.formatted(.dateTime.day().month(.abbreviated))
        }
    }

    /// `ago` with the hours written out, for a line that has the room.
    static func longAgo(_ date: Date, now: Date) -> String {
        let seconds = max(0, now.timeIntervalSince(date))
        guard seconds >= 3600, seconds < 86_400 else { return ago(date, now: now) }
        let hours = Int(seconds / 3600)
        return hours == 1 ? "1 hour ago" : "\(hours) hours ago"
    }

    /// The same age for VoiceOver, which reads "4m" as metres.
    static func spokenAge(_ date: Date, now: Date) -> String {
        if now.timeIntervalSince(date) < 60 { return "now" }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .full
        return formatter.localizedString(for: date, relativeTo: now)
    }

    /// The number on a badge: "3", "12", "99+". `nil` when there is nothing to count.
    static func badge(_ count: Int) -> String? {
        count <= 0 ? nil : count > 99 ? "99+" : "\(count)"
    }

    /// "Out of usage until 21:02", with the day when the reset is not today.
    public static func outOfUsage(_ resetsAt: Date?, now: Date, calendar: Calendar = .current) -> String {
        guard let resetsAt, resetsAt > now else { return "Out of usage" }
        let parts = calendar.dateComponents([.hour, .minute], from: resetsAt)
        let time = String(format: "%d:%02d", parts.hour ?? 0, parts.minute ?? 0)
        if calendar.isDate(resetsAt, inSameDayAs: now) { return "Out of usage until \(time)" }
        return "Out of usage until \(resetsAt.formatted(.dateTime.weekday(.abbreviated))) \(time)"
    }

    /// "2 approvals and 1 question". What is neither is named when it is alone, and counted when it is not.
    static func waiting(_ items: [InboxItem]) -> String {
        let questions = items.filter(\.isQuestion).count
        let others = items.filter(\.isOther)
        let approvals = items.count - questions - others.count
        if others.count == items.count {
            if items.count == 1, case .waiting(let only) = others[0] { return "\(only.title) · \(only.subtitle)" }
            return "Open the Inbox to see why"
        }
        var parts: [String] = []
        if approvals > 0 { parts.append(plural(approvals, "approval")) }
        if questions > 0 { parts.append(plural(questions, "question")) }
        if !others.isEmpty { parts.append("\(others.count) other") }
        return parts.joined(separator: " and ")
    }

    /// "3 things need you", "1 thing needs you"
    static func needsYou(_ count: Int) -> String { count == 1 ? "1 thing needs you" : "\(count) things need you" }

    public static func plural(_ count: Int, _ noun: String) -> String { "\(count) \(noun)\(count == 1 ? "" : "s")" }

    /// "2m 4s", as the web and the desktop write it.
    public static func elapsed(milliseconds: Double) -> String {
        let total = max(1, Int((milliseconds / 1000).rounded()))
        if total < 60 { return "\(total)s" }
        return total % 60 == 0 ? "\(total / 60)m" : "\(total / 60)m \(total % 60)s"
    }

    /// "84 KB", "1.2 MB".
    public static func bytes(_ count: Int) -> String {
        if count < 1024 { return "\(count) B" }
        if count < 1024 * 1024 { return "\(count / 1024) KB" }
        return String(format: "%.1f MB", Double(count) / 1_048_576)
    }

    /// "12,480"
    static func grouped(_ count: Int) -> String {
        count.formatted(.number.grouping(.automatic).locale(Locale(identifier: "en_US")))
    }
}
