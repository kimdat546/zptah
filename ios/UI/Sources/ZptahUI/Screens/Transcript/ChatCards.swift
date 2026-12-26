import SwiftUI

/// Above the first message shown: the page before it is on its way, or did not come.
struct EarlierMessages: View {
    let failed: Bool
    /// The computer's name while it cannot be reached.
    let offline: String?
    let retry: () -> Void

    var body: some View {
        // Both are one line of the same height: what is being read below must not move when a page fails.
        HStack(spacing: 8) {
            if failed {
                Icon(.warning, size: 16).foregroundStyle(Tone.warning).accessibilityHidden(true)
                Text(offline.map { "\($0) is offline" } ?? "Earlier messages did not load").type(.meta, Tone.soft)
                Button(action: retry) { Text("Retry").type(.metaMedium, Tone.accent).padding(.horizontal, 6).touchTarget(height: 24) }
                    .buttonStyle(PressableStyle())
                    .accessibilityLabel("Retry loading earlier messages")
            } else {
                Spinner(size: 16)
                Text("Loading earlier messages").type(.meta)
            }
        }
        .foregroundStyle(Tone.muted)
        .frame(maxWidth: .infinity, minHeight: 24)
        .accessibilityElement(children: failed ? .contain : .combine)
    }
}

/// S27: the reactions and actions that open under a message. Reactions stay on this phone. The user's own messages have
/// neither reactions nor "Mark unread".
struct MessageActions: View {
    var reaction: String?
    let isMono: Bool
    var onReact: ((String) -> Void)?
    /// `nil` on a phone that cannot send.
    var onReply: (() -> Void)?
    let onCopy: () -> Void
    var onUnread: (() -> Void)?

    static let reactions = ["👍", "❤️", "🎉", "👀", "🙏", "🔥", "😂"]

    /// The design draws the heart as a plain glyph, not as the red emoji.
    static func glyph(_ reaction: String) -> String { reaction == "❤️" ? "\u{2665}\u{FE0E}" : reaction }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let onReact { HStack(spacing: 0) {
                ForEach(Self.reactions, id: \.self) { emoji in
                    Button { onReact(emoji) } label: {
                        Text(Self.glyph(emoji)).font(.system(size: 22)).foregroundStyle(Tone.text)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(emoji == reaction ? Tone.rail : .clear, in: Circle())
                    }
                    .buttonStyle(PressableStyle())
                    .accessibilityLabel("React \(emoji)")
                    .accessibilityAddTraits(emoji == reaction ? .isSelected : [])
                }
            }
            .padding(.horizontal, 4)
            .padding(.vertical, 6)
            .background(Tone.raised, in: Capsule()) }
            VStack(spacing: 0) {
                if let onReply {
                    action(.reply, "Reply", onReply)
                    divider
                }
                action(.copy, "Copy", onCopy)
                if isMono, let onUnread {
                    divider
                    action(.chat, "Mark unread", onUnread)
                }
            }
            .background(Tone.raised)
            .clipShape(RoundedRectangle(cornerRadius: Metric.groupRadius, style: .continuous))
            if onReact != nil {
                Text(isMono ? "Reactions stay on this phone. They are not sent to the Mono." : "Reactions stay on this phone.")
                    .type(.meta, Tone.muted)
                    .padding(.top, 6)
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    private var divider: some View { Rectangle().fill(Tone.border).frame(height: 1).padding(.leading, Metric.rowInset) }

    private func action(_ icon: IconName, _ title: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) { ListRow(icon: icon, title: title, trailing: .none) }.buttonStyle(RowButtonStyle())
    }
}

/// S62: the steps of the turn that runs, on a rail.
struct StepList: View {
    let steps: [WorkStepRow]

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(steps.enumerated()), id: \.element.id) { index, step in
                HStack(spacing: 12) {
                    VStack(spacing: 2) {
                        rail
                        Icon(icon(step.kind), size: 16).foregroundStyle(step.failed ? Tone.danger : Tone.muted)
                        rail
                    }
                    .frame(width: 18)
                    Text(step.label).type(.labelRegular, Tone.soft).lineLimit(1).truncationMode(.middle)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if let note = step.note { Text(note).type(.codeSmall, Tone.muted) }
                }
                .frame(minHeight: 40)
                .accessibilityElement(children: .combine)
                .accessibilityValue(step.failed ? "Failed" : "")
            }
        }
        .padding(.leading, 0)
    }

    private var rail: some View { Rectangle().fill(Tone.rail).frame(width: 1).frame(maxHeight: .infinity) }

    private func icon(_ kind: WorkStepRow.Kind) -> IconName { kind.icon }
}

private extension WorkStepRow.Kind {
    var icon: IconName {
        switch self {
        case .read: .file
        case .edit: .edit
        case .run: .terminal
        case .agent: .bot
        case .search: .search
        case .other: .circle
        }
    }
}

/// The work of a turn with the agent's notes between the steps. Every step is closed until it is tapped.
struct WorkEntryList: View {
    let entries: [WorkEntry]
    @State private var open: Set<String> = []

    var body: some View {
        // Lazy: a long turn has hundreds of steps, and a note is Markdown.
        LazyVStack(alignment: .leading, spacing: 4) {
            ForEach(entries) { entry in
                switch entry {
                case .note(_, let text): MarkdownView(text: text, color: Tone.soft).padding(.vertical, 6)
                case .phase(let step, let calls): phase(step, calls)
                }
            }
        }
    }

    @ViewBuilder private func phase(_ step: WorkStepRow, _ calls: [WorkStepRow]) -> some View {
        // A step with one label says nothing more when it is opened.
        let opens = calls.count > 1 || calls.contains { $0.label != step.label }
        let isOpen = open.contains(step.id)
        Button { if isOpen { open.remove(step.id) } else { open.insert(step.id) } } label: {
            HStack(spacing: 12) {
                Icon(step.kind.icon, size: 16).foregroundStyle(step.failed ? Tone.danger : Tone.muted).frame(width: 18)
                Text(step.label).type(.labelRegular, Tone.soft).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                if step.failed { Text("Failed").type(.meta, Tone.danger) }
                if opens {
                    if calls.count > 1 { Text("\(calls.count)").type(.meta, Tone.muted) }
                    Icon(isOpen ? .chevronDown : .chevronRight, size: 16).foregroundStyle(Tone.muted)
                }
            }
            .frame(minHeight: Metric.touch)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .allowsHitTesting(opens)
        .accessibilityLabel(step.failed ? "\(step.label), failed" : step.label)
        .accessibilityValue(!opens ? "" : "\(calls.count == 1 ? "1 step" : "\(calls.count) steps"), \(isOpen ? "expanded" : "collapsed")")
        .accessibilityRemoveTraits(opens ? [] : .isButton)
        if isOpen {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(calls) { call in
                    Text(call.label).type(.meta, call.failed ? Tone.danger : Tone.muted)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityLabel(call.failed ? "\(call.label), failed" : call.label)
                }
            }
            .padding(.leading, 12)
            .overlay(alignment: .leading) { Rectangle().fill(Tone.rail).frame(width: 1) }
            .padding(.leading, 9)
            .padding(.bottom, 6)
        }
    }
}

/// S38: a message one Mono sent another.
struct MonoNoteCard: View {
    let note: MonoNote

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                PixelMono(note.fromLook, size: 20)
                Text(note.from).type(.metaMedium)
                Icon(.chevronRight, size: 14).foregroundStyle(Tone.muted)
                PixelMono(note.toLook, size: 20)
                Text(note.to).type(.metaMedium)
                Text(note.time).type(.caption, Tone.muted)
            }
            .frame(minHeight: 24)
            Text(note.text).type(.labelRegular, Tone.soft)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(EdgeInsets(top: 12, leading: 14, bottom: 14, trailing: 14))
        .background(Tone.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(note.from) to \(note.to), \(note.time): \(note.text)")
    }
}

/// S161: why the agent stopped, and what can be done about it from here.
struct FailureCard: View {
    let failure: Failure
    let onDetails: () -> Void
    let onSwitchAccount: (() -> Void)?
    let onRetry: (() -> Void)?

    var body: some View {
        VStack(spacing: 12) {
            if failure.accountGone {
                Banner(icon: .lock, title: failure.title, subtitle: failure.message, style: .danger)
            } else {
                Button(action: onDetails) { Banner(icon: .warning, title: failure.title, subtitle: failure.message, style: .danger, action: "Details") }
                    .buttonStyle(PressableStyle())
            }
            if rows.count > 0 {
                RowGroup(rows, id: \.self) { row in
                    Button { row == "account" ? onSwitchAccount?() : onRetry?() } label: {
                        if row == "account" {
                            ListRow(icon: .account, title: "Switch account", subtitle: "Opens a new chat")
                        } else {
                            ListRow(icon: .refresh, title: "Try again", trailing: .none)
                        }
                    }
                    .buttonStyle(RowButtonStyle())
                }
            }
        }
    }

    private var rows: [String] {
        [failure.accountGone && onSwitchAccount != nil ? "account" : nil, failure.canRetry && onRetry != nil ? "retry" : nil].compactMap { $0 }
    }
}

/// A long message of the user, four lines until "Show more".
struct UserBubble: View {
    let text: String
    var own: ChatItem.Own?
    /// Who reacted.
    var mono = "The Mono"
    /// Opens the actions of the message. Without them the words can be selected instead.
    var onActions: (() -> Void)?
    /// What was sent with the words, above them.
    var files: MessageFiles?
    @State private var expanded = false

    static func isLong(_ text: String) -> Bool { text.count > 140 || text.split(separator: "\n").count > 4 }
    private var long: Bool { Self.isLong(text) }

    var body: some View {
        VStack(alignment: .trailing, spacing: 6) {
            if let via = own?.via { Text("From you, via \(via)").type(.caption, Tone.muted).accessibilityHidden(true) }
            files
            if !text.isEmpty { words } else { reaction }
            if long {
                Button(expanded ? "Show less" : "Show more") { expanded.toggle() }
                    .buttonStyle(PressableStyle())
                    .type(.metaMedium, Tone.accent)
                    .touchTarget(height: 18)
            }
            if let time = own?.time { Text(time).type(.caption, Tone.muted).padding(.trailing, 6).accessibilityHidden(true) }
        }
        .padding(.leading, 48)
        .frame(maxWidth: .infinity, alignment: .trailing)
    }

    @ViewBuilder private var words: some View {
        let bubble = Text(text)
            .type(.body)
            .accessibilityLabel(spoken)
            .lineLimit(long && !expanded ? 4 : nil)
            .padding(.horizontal, 16)
            .padding(.vertical, 9.5)
            .background(Tone.bubble, in: RoundedRectangle(cornerRadius: 21, style: .continuous))
            .overlay(alignment: .topLeading) {
                reaction.offset(x: -14, y: -10).accessibilityHidden(true)
            }
            .padding(.top, own?.reaction == nil ? 0 : 6)
        if let onActions {
            bubble
                .contentShape(Rectangle())
                .onLongPressGesture(perform: onActions)
                .accessibilityAction(named: "Message actions", onActions)
        } else {
            bubble.textSelection(.enabled)
        }
    }

    @ViewBuilder private var reaction: some View {
        if let reaction = own?.reaction {
            Text(MessageActions.glyph(reaction)).font(.system(size: 14))
                .padding(.horizontal, 7).padding(.vertical, 3)
                .background(Tone.raised, in: Capsule())
                .overlay(Capsule().strokeBorder(Tone.background, lineWidth: 2))
                .accessibilityLabel("\(mono) reacted \(reaction)")
        }
    }

    private var spoken: String {
        let who = own?.via.map { "You, via \($0)" } ?? "You"
        let said = [who, own?.time].compactMap { $0 }.joined(separator: ", ") + ": \(text)"
        return own?.reaction.map { "\(said). \(mono) reacted \($0)" } ?? said
    }
}
