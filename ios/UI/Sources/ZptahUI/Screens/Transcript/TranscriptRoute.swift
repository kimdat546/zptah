import SwiftUI

/// The pages of part 3.4: what a chat opens. Each route carries what its page needs.
public enum TranscriptRoute: Hashable, Sendable {
    case activity(ActivityDetail)
    case image(FileRef)
    case document(DocumentRef)
    case html(FileRef)
    /// Markdown, code, text, or a file whose kind only the computer knows.
    case file(FileRef)
    /// A video or a recording.
    case media(FileRef)
    case diagram(DiagramRef)
}

struct TranscriptDestination: View {
    let store: AppStore
    let route: TranscriptRoute

    var body: some View {
        switch route {
        case .activity(let activity): ActivityScreen(store: store, activity: activity)
        case .image(let ref): ImageScreen(store: store, ref: ref)
        case .document(let ref): DocumentScreen(store: store, ref: ref)
        case .html(let ref): HtmlScreen(store: store, ref: ref)
        case .file(let ref): ChatFileScreen(store: store, ref: ref)
        case .media(let ref): MediaScreen(store: store, ref: ref)
        case .diagram(let ref): DiagramScreen(store: store, ref: ref)
        }
    }
}
