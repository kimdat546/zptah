import SwiftUI

/// The files of a message of the user's own, above its words: pictures as thumbnails, other files as chips.
struct MessageFiles: View {
    enum Files {
        /// Only how many there are.
        case count(Int)
        case known([SentFile])
        /// The shapes without the pictures.
        case unsure([SentFile])
    }

    let files: Files
    /// "You, 9:40", said before each file.
    var spoken = "You"
    let computer: String
    /// The bytes of a picture.
    var data: (SentFile) async -> Data? = { _ in nil }
    @State private var previewed: Previewed?
    @State private var asked = false

    private struct Previewed: Identifiable {
        let files: [ComposerAttachment]
        let id: String
    }

    var body: some View {
        VStack(alignment: .trailing, spacing: 6) {
            switch files {
            case .count(let count): chip(count == 1 ? "1 attachment" : "\(count) attachments", icon: .attach)
            case .known(let files), .unsure(let files):
                let pictures = files.filter(\.isPicture)
                if !pictures.isEmpty { grid(pictures) }
                ForEach(files.filter { !$0.isPicture }) { chip(HiddenText.name($0.name), icon: .file) }
            }
        }
        .fullScreenCover(item: $previewed) { shown in
            AttachmentPreview(files: shown.files, shown: shown.id, onRemove: nil) { previewed = nil }
        }
        .alert("See it on \(computer)", isPresented: $asked) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("\(computer) does not send this phone the files of a message. Open this chat there to see them.")
        }
    }

    // MARK: Pictures

    static let gap: CGFloat = 4
    private static let widest = CGSize(width: 240, height: 280)

    /// One picture in its own shape, within bounds; several as squares.
    static func tile(_ file: SentFile, of count: Int) -> CGSize {
        guard count == 1 else {
            let side: CGFloat = count == 2 || count == 4 ? 118 : 77
            return CGSize(width: side, height: side)
        }
        guard let width = file.width, let height = file.height, width > 0, height > 0 else { return CGSize(width: 160, height: 160) }
        let scale = min(widest.width / width, widest.height / height)
        return CGSize(width: max(96, (width * scale).rounded()), height: max(72, (height * scale).rounded()))
    }

    static func rows(_ files: [SentFile]) -> [[SentFile]] {
        let columns = files.count == 2 || files.count == 4 ? 2 : 3
        return stride(from: 0, to: files.count, by: columns).map { Array(files[$0..<min($0 + columns, files.count)]) }
    }

    private func grid(_ pictures: [SentFile]) -> some View {
        VStack(alignment: .trailing, spacing: Self.gap) {
            ForEach(Self.rows(pictures), id: \.first?.id) { row in
                HStack(spacing: Self.gap) {
                    ForEach(row) { file in
                        let number = (pictures.firstIndex { $0.id == file.id } ?? 0) + 1
                        Button { open(file, of: pictures) } label: {
                            SentThumbnail(file: file, size: Self.tile(file, of: pictures.count), hidden: isUnsure, data: data)
                        }
                        .buttonStyle(PressableStyle())
                        .accessibilityLabel("\(spoken): picture" + (pictures.count > 1 ? " \(number) of \(pictures.count)" : "") + (isUnsure ? "" : ", \(HiddenText.name(file.name))"))
                        .accessibilityHint(isUnsure ? "" : "Shows it full screen")
                    }
                }
            }
        }
    }

    private var isUnsure: Bool { if case .unsure = files { true } else { false } }

    private func open(_ file: SentFile, of pictures: [SentFile]) {
        guard !isUnsure else { asked = true; return }
        Task {
            var read: [ComposerAttachment] = []
            for picture in pictures {
                if let data = await data(picture) { read.append(ComposerAttachment(id: picture.id, name: picture.name, mimeType: "image/jpeg", data: data)) }
            }
            if read.contains(where: { $0.id == file.id }) { previewed = Previewed(files: read, id: file.id) } else { asked = true }
        }
    }

    // MARK: Chips

    private func chip(_ name: String, icon: IconName) -> some View {
        Button { asked = true } label: {
            HStack(spacing: 8) {
                Icon(icon, size: 18).foregroundStyle(Tone.soft)
                Text(name).type(.labelRegular).lineLimit(2).truncationMode(.middle).multilineTextAlignment(.leading)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .frame(minHeight: Metric.touch)
            .background(Tone.bubble, in: RoundedRectangle(cornerRadius: 21, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .accessibilityLabel("\(spoken): \(name)")
        .accessibilityHint("Says where it can be seen")
    }
}

/// Always as large as `size`, so nothing moves when the picture is there.
private struct SentThumbnail: View {
    let file: SentFile
    let size: CGSize
    let hidden: Bool
    let data: (SentFile) async -> Data?
    @State private var image: CGImage?

    /// Three pixels a point of the longer side, and enough for a crop.
    private var side: Int { max(size.width, size.height) > 120 ? 840 : 480 }

    var body: some View {
        ZStack {
            Tone.raised
            if !hidden, let image = image ?? SentThumbnails.image(file.id, side) {
                Image(decorative: image, scale: 1).resizable().scaledToFill()
            } else {
                Icon(.image, size: 24).foregroundStyle(Tone.muted)
            }
        }
        .frame(width: size.width, height: size.height)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .contentShape(Rectangle())
        .task(id: "\(file.id)/\(hidden)") {
            guard !hidden, image == nil, SentThumbnails.image(file.id, side) == nil, let bytes = await data(file) else { return }
            guard let read = await PictureData.decode(bytes, maxSide: side), !Task.isCancelled else { return }
            SentThumbnails.keep(read, file.id, side)
            image = read
        }
    }
}

/// Thumbnails that were drawn, in memory.
@MainActor
enum SentThumbnails {
    private static let cache = {
        let cache = NSCache<NSString, CGImage>()
        cache.totalCostLimit = 48 * 1024 * 1024
        return cache
    }()

    static func image(_ id: String, _ side: Int) -> CGImage? { cache.object(forKey: "\(side)/\(id)" as NSString) }
    static func keep(_ image: CGImage, _ id: String, _ side: Int) { cache.setObject(image, forKey: "\(side)/\(id)" as NSString, cost: image.bytesPerRow * image.height) }
    static func clear() { cache.removeAllObjects() }
}

/// The message with files that is on its way.
struct OutgoingView: View {
    let message: OutgoingFiles
    let computer: String

    var body: some View {
        VStack(alignment: .trailing, spacing: 6) {
            UserBubble(text: message.text, files: MessageFiles(message.attachments, computer: computer))
            HStack(spacing: 6) {
                if !message.taken { Spinner(size: 12) }
                Text(message.taken ? "Sent" : "Sending…").type(.caption)
            }
            .foregroundStyle(Tone.muted)
            .padding(.trailing, 6)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(message.taken ? "Sent" : "Sending")
            .accessibilityAddTraits(.isStaticText)
        }
    }
}

extension MessageFiles {
    /// Files still held by the phone.
    init(_ attachments: [ComposerAttachment], computer: String) {
        self.init(files: .known(attachments.map(SentFile.init)), computer: computer) { file in attachments.first { $0.id == file.id }?.data }
    }

    /// The files of a message in the chat; `nil` when it has none.
    @MainActor init?(_ item: ChatItem, in chat: ChatStore, computer: String) {
        guard let own = item.own, own.files > 0 else { return nil }
        let files: Files = switch chat.knownFiles[item.id] {
        case .files(let known): .known(known)
        case .unsure(let known): .unsure(known)
        case nil: .count(own.files)
        }
        let all = chat.sent?.all
        self.init(files: files, spoken: ["You", own.time].compactMap { $0 }.joined(separator: ", "), computer: computer) { await all?.data($0) }
    }
}
