import SwiftUI

/// S03 Inbox, with nothing waiting (S15).
struct InboxScreen: View {
    enum Filter: CaseIterable { case all, approvals, questions }

    let store: AppStore
    let topRequest: Int
    @State private var filter = Filter.all
    @State private var alwaysChat: ChatStore?

    var body: some View {
        let now = store.clock()
        let items = Self.filtered(store.inbox, filter)
        let filtered = store.loaded && store.answeredNotice == nil
        TabScreen(store: store, title: "Inbox", filters: filtered ? AnyView(chips) : nil, topRequest: topRequest) {
            ConnectionBanner(store: store)
            if let notice = store.answeredNotice {
                Banner(icon: .success, title: "This was already answered", subtitle: notice, style: .success).padding(.top, 14)
                if !store.inbox.isEmpty {
                    PartLabel(text: "Still waiting").padding(.top, 20)
                    stillWaiting.padding(.top, 8)
                }
            } else if store.loaded {
                chips
                    .padding(.top, 14)
                    .padding(.bottom, 2)
            }
            if !store.loaded, store.answeredNotice == nil { unread }
            ForEach(store.answeredNotice == nil ? items : []) { item in
                Group {
                    switch item {
                    case .approval(let request):
                        let request = store.resolved(request)
                        ApprovalCard(
                            request: request, now: now, answers: store.answers(for: request), canControl: store.computer.canControl,
                            state: store.state(request), computer: store.computer.name,
                            onDetails: { store.path.append(.approvals(.request(request.chat, id: request.id))) },
                            onAlways: { alwaysChat = ChatStore(request.chat); alwaysChat?.sheet = .alwaysAllow(request) }
                        ) { answer in
                            Task { await store.answer(request, with: answer) }
                        }
                    case .waiting(let waiting):
                        RowGroup([waiting], id: \.self) { waiting in
                            Button {
                                store.path.append(.approvals(waiting.kind == .question ? .question(waiting.chat) : .request(waiting.chat, id: nil)))
                            } label: {
                                ListRow(icon: waiting.kind == .question ? .chat : waiting.kind == .other ? .alert : .shield, title: waiting.title, subtitle: waiting.subtitle)
                            }
                            .buttonStyle(RowButtonStyle())
                        }
                    }
                }
                .padding(.top, 10)
            }
            if items.isEmpty, store.loaded, store.answeredNotice == nil {
                if store.computer.status == .online {
                    EmptyState(icon: .success, iconColor: Tone.success, title: "You're all caught up", message: "Approvals and questions from your Monos and sessions land here.").padding(.top, 20)
                } else {
                    // Something may wait by now: this phone cannot know.
                    EmptyState(icon: .clock, title: "Nothing was waiting", message: "That is the last this phone heard. New approvals and questions show once \(store.computer.name) is connected.").padding(.top, 20)
                }
                if !store.lookBack.isEmpty {
                    PartLabel(text: "Look back").padding(.top, 30)
                    RowGroup(store.lookBack, id: \.self) { entry in
                        Button { store.path.append(.upcoming(entry.title)) } label: {
                            ListRow(icon: IconName(rawValue: entry.icon) ?? .info, title: entry.title, subtitle: entry.subtitle, trailing: .none)
                        }
                        .buttonStyle(RowButtonStyle())
                    }
                    .padding(.top, 8)
                }
            }
        }
        .animation(.easeOut(duration: 0.2), value: store.inbox)
        .bottomSheet(item: Binding(get: { alwaysChat?.sheet }, set: { if $0 == nil { alwaysChat = nil } }), height: ChatSheetView.height) { sheet in
            if let alwaysChat { ChatSheetView(store: store, chat: alwaysChat, sheet: sheet) { self.alwaysChat = nil } }
        }
    }

    private var chips: some View {
        ChipRow {
            FilterChip(label: "Needs you · \(store.inbox.count)", isSelected: filter == .all) { filter = .all }
            FilterChip(label: "Approvals", isSelected: filter == .approvals) { filter = .approvals }
            FilterChip(label: "Questions", isSelected: filter == .questions) { filter = .questions }
        }
    }

    /// Nothing was read yet, which must not look like nothing waits.
    @ViewBuilder private var unread: some View {
        switch store.computer.status {
        case .offline, .noRelay:
            EmptyState(icon: .clock, title: "Not loaded yet", message: "Approvals and questions show once \(store.computer.name) is connected.").padding(.top, 20)
        case .online, .connecting, .reconnecting:
            if store.loadFailed { WorkspaceFailed(store: store, title: "Could not load your Inbox") } else {
                LoadingRows(count: 3, computer: store.computer.name).padding(.top, 14)
            }
        }
    }

    /// What else waits, below the notice that one request is gone (S227).
    private var stillWaiting: some View {
        RowGroup(store.inbox, id: \.self) { item in
            let chat = item.chat
            let mono = chat.kind == .mono ? store.mono(chat.id) : nil
            let words: (String, String) = switch item {
            case .approval(let request): (request.asker, request.title)
            case .waiting(let waiting): (waiting.title, waiting.subtitle)
            }
            Button {
                let question = item.isQuestion
                store.go(to: question ? .question(chat) : .approval(chat, id: nil))
            } label: {
                HStack(spacing: 14) {
                    if let mono { PixelMono(mono.look, size: 40) } else { Icon(item.isOther ? .alert : .shield).frame(width: 40) }
                    VStack(alignment: .leading, spacing: 1) {
                        Text(HiddenText.line(words.0)).type(.row).lineLimit(1)
                        Text(HiddenText.line(words.1)).type(.meta, Tone.muted).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    VStack(alignment: .trailing, spacing: 6) {
                        if case .waiting(let waiting) = item, let at = waiting.at { Text(Format.age(at, now: store.clock())).type(.caption, Tone.muted) }
                        StatusPill(text: "Needs you", style: .warning)
                    }
                }
                .padding(.horizontal, 14)
                .frame(minHeight: 76)
                .contentShape(Rectangle())
                .accessibilityElement(children: .combine)
            }
            .buttonStyle(RowButtonStyle())
        }
    }

    static func filtered(_ items: [InboxItem], _ filter: Filter) -> [InboxItem] {
        switch filter {
        case .all: items
        case .approvals: items.filter { !$0.isQuestion && !$0.isOther }
        case .questions: items.filter(\.isQuestion)
        }
    }
}
