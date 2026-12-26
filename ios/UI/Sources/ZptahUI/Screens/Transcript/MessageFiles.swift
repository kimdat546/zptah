import SwiftUI
import UIKit

/// A file of a message as it is drawn.
struct MessageFile: Identifiable, Hashable {
    let id: String
    let name: String
    let isPicture: Bool
    /// The size of the picture, when it is known before the picture is there.
    var size: CGSize?
    /// Sent from this phone, which may still have it.
    var sent: SentFile?
    /// How the computer is asked for it.
    var ask: PictureAsk?

    init(_ file: SentFile, ask: PictureAsk? = nil) {
        id = file.id
        name = file.name
        isPicture = file.isPicture
        if let width = file.width, let height = file.height { size = CGSize(width: width, height: height) }
        sent = file
        self.ask = ask
    }

    init(_ file: ListedFiles.File, ask: PictureAsk) {
        id = ask.place
        name = file.name
        isPicture = file.isPicture
        self.ask = file.isPicture ? ask : nil
    }
}

/// The files of a message of the user's own, above its words: pictures as thumbnails, other files as chips.
struct MessageFiles: View {
    enum Files: Equatable {
        /// Only how many there are.
        case count(Int)
        case known([MessageFile])
        /// The shapes without the pictures.
        case unsure([MessageFile])
    }

    let files: Files
    /// "You, 9:40", said before each file.
    var spoken = "You"
    let computer: String
    /// The bytes of a picture sent from this phone.
    var data: (SentFile) async -> Data? = { _ in nil }
    /// Those of the computer; `nil` when it sends none.
    var pictures: RemotePictures?
    /// The computer can be asked now.
    var online = true
    @State private var previewed: Previewed?
    @State private var asked = false
    /// Goes up when the full screen closes: a picture that came there is drawn in the chat too.
    @State private var looks = 0

    private struct Previewed: Identifiable {
        let files: [ComposerAttachment]
        let id: String
        let loads: [String: () async throws -> Data]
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
        .fullScreenCover(item: $previewed, onDismiss: { looks += 1 }) { shown in
            AttachmentPreview(files: shown.files, shown: shown.id, loads: shown.loads, computer: computer, onRemove: nil) { previewed = nil }
        }
        .alert("See it on \(computer)", isPresented: $asked) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(pictures == nil ? "\(computer) does not send this phone the files of a message. Open this chat there to see them."
                : "\(computer) sends this phone only the pictures of a message. Open this chat there to see its other files.")
        }
    }

    // MARK: Pictures

    static let gap: CGFloat = 4
    private static let widest = CGSize(width: 240, height: 280)

    /// One picture in its own shape, within bounds; several as squares, and one whose shape is not known: it does not
    /// change once the picture is there.
    static func tile(_ file: MessageFile, of count: Int) -> CGSize {
        guard count == 1 else {
            let side: CGFloat = count == 2 || count == 4 ? 118 : 77
            return CGSize(width: side, height: side)
        }
        guard let size = file.size, size.width > 0, size.height > 0 else { return CGSize(width: 160, height: 160) }
        let scale = min(widest.width / size.width, widest.height / size.height)
        return CGSize(width: max(96, (size.width * scale).rounded()), height: max(72, (size.height * scale).rounded()))
    }

    static func rows(_ files: [MessageFile]) -> [[MessageFile]] {
        let columns = files.count == 2 || files.count == 4 ? 2 : 3
        return stride(from: 0, to: files.count, by: columns).map { Array(files[$0..<min($0 + columns, files.count)]) }
    }

    private func grid(_ shown: [MessageFile]) -> some View {
        VStack(alignment: .trailing, spacing: Self.gap) {
            ForEach(Self.rows(shown), id: \.first?.id) { row in
                HStack(spacing: Self.gap) {
                    ForEach(row) { file in
                        let number = (shown.firstIndex { $0.id == file.id } ?? 0) + 1
                        SentThumbnail(
                            file: file, size: Self.tile(file, of: shown.count), hidden: isUnsure, data: data, pictures: pictures, online: online, looks: looks,
                            label: "\(spoken): picture" + (shown.count > 1 ? " \(number) of \(shown.count)" : "") + (isUnsure ? "" : ", \(HiddenText.name(file.name))")
                        ) { open(file, of: shown) }
                    }
                }
            }
        }
    }

    private var isUnsure: Bool { if case .unsure = files { true } else { false } }

    private func open(_ file: MessageFile, of shown: [MessageFile]) {
        guard !isUnsure else { asked = true; return }
        Task {
            var read: [ComposerAttachment] = []
            var loads: [String: () async throws -> Data] = [:]
            for picture in shown {
                if let sent = picture.sent, let data = await data(sent) {
                    read.append(ComposerAttachment(id: picture.id, name: picture.name, mimeType: "image/jpeg", data: data))
                } else if let ask = picture.ask, let pictures {
                    read.append(ComposerAttachment(id: picture.id, name: picture.name, mimeType: "image/jpeg", data: Data()))
                    loads[picture.id] = { try await pictures.large(ask) }
                }
            }
            if read.contains(where: { $0.id == file.id }) { previewed = Previewed(files: read, id: file.id, loads: loads) } else { asked = true }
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

/// Always as large as `size`, so nothing moves when the picture is there, or does not come.
private struct SentThumbnail: View {
    let file: MessageFile
    let size: CGSize
    let hidden: Bool
    let data: (SentFile) async -> Data?
    let pictures: RemotePictures?
    let online: Bool
    let looks: Int
    let label: String
    let onOpen: () -> Void
    @State private var image: CGImage?
    @State private var failed = false

    /// Read again when any of these changes.
    private struct Source: Hashable {
        let id: String
        let hidden: Bool
        let ask: PictureAsk?
        let online: Bool
        let looks: Int
    }

    /// Three pixels a point of the longer side, and enough for a crop.
    private var side: Int { max(size.width, size.height) > 120 ? 840 : 480 }
    /// Less from the computer: each one is sent over the relay.
    private var asked: Int { max(size.width, size.height) > 120 ? 640 : 400 }

    private var known: CGImage? {
        image ?? (file.sent == nil ? nil : SentThumbnails.image(file.id, side)) ?? file.ask.flatMap { pictures?.drawn($0, side: asked) }
    }

    var body: some View {
        let shown = hidden ? nil : known
        Button(action: onOpen) {
            ZStack {
                Tone.raised
                if let shown {
                    Image(decorative: shown, scale: 1).resizable().scaledToFill()
                } else {
                    VStack(spacing: 4) {
                        Icon(.image, size: 24)
                        if failed { Text(HiddenText.name(file.name)).type(.caption).lineLimit(2).truncationMode(.middle).multilineTextAlignment(.center) }
                    }
                    .foregroundStyle(Tone.muted)
                    .padding(6)
                }
            }
            .frame(width: size.width, height: size.height)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .accessibilityLabel(label)
        .accessibilityValue(shown != nil || file.ask == nil ? "" : failed ? "Not loaded" : "Loading")
        .accessibilityHint(hidden ? "" : "Shows it full screen")
        .task(id: Source(id: file.id, hidden: hidden, ask: file.ask, online: online, looks: looks)) { await read() }
    }

    private func read() async {
        guard !hidden, known == nil else { return }
        if let sent = file.sent, let bytes = await data(sent), let read = await PictureData.decode(bytes, maxSide: side) {
            guard !Task.isCancelled else { return }
            SentThumbnails.keep(read, file.id, side)
            image = read
            return
        }
        guard let ask = file.ask, let pictures else { return }
        failed = false
        do { image = try await pictures.thumbnail(ask, side: asked) } catch { if !Task.isCancelled { failed = true } }
    }
}

/// Thumbnails that were drawn, in memory. The ones not used for longest go first; `NSCache` takes its limit only as a hint
/// and went several times over it.
@MainActor
enum SentThumbnails {
    static let limit = 48 * 1024 * 1024
    private static var images: [String: (image: CGImage, bytes: Int, used: Int)] = [:]
    private static var bytes = 0
    private static var uses = 0
    private static let warnings = NotificationCenter.default.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main) { _ in
        MainActor.assumeIsolated { clear() }
    }

    static func image(_ id: String, _ side: Int) -> CGImage? {
        let key = "\(side)/\(id)"
        uses += 1
        images[key]?.used = uses
        return images[key]?.image
    }

    static func keep(_ image: CGImage, _ id: String, _ side: Int) {
        _ = warnings
        let key = "\(side)/\(id)", size = image.bytesPerRow * image.height
        uses += 1
        bytes += size - (images[key]?.bytes ?? 0)
        images[key] = (image, size, uses)
        while bytes > limit, let oldest = images.min(by: { $0.value.used < $1.value.used }) {
            bytes -= oldest.value.bytes
            images[oldest.key] = nil
        }
    }

    static func clear() {
        images = [:]
        bytes = 0
    }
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
        self.init(files: .known(attachments.map { MessageFile(SentFile($0)) }), computer: computer) { file in attachments.first { $0.id == file.id }?.data }
    }

    /// The files of a message in the chat; `nil` when it has none.
    @MainActor init?(_ item: ChatItem, in chat: ChatStore, store: AppStore) {
        guard let own = item.own, own.files > 0 else { return nil }
        let all = chat.sent?.all
        self.init(files: Self.files(own, chat.knownFiles[item.id], in: chat.ref, sendsPictures: store.sendsPictures),
                  spoken: ["You", own.time].compactMap { $0 }.joined(separator: ", "), computer: store.computer.name,
                  data: { await all?.data($0) }, pictures: store.sendsPictures ? chat.pictures : nil, online: store.computer.status == .online)
    }

    /// What this phone sent is used first, then what the computer lists, then the number.
    static func files(_ own: ChatItem.Own, _ known: KnownFiles?, in chat: ChatRef, sendsPictures: Bool) -> Files {
        let listed = sendsPictures ? own.listed : nil
        let asks = (listed?.files ?? []).enumerated().map { index, file in
            PictureAsk(chat: chat, turnId: listed?.turnId ?? "", itemId: listed?.itemId ?? "", index: index, name: file.name, at: own.at)
        }
        if case .files(let known) = known {
            return .known(known.enumerated().map { index, file in
                // Asked for when iOS has emptied the caches.
                let same = known.count == asks.count && file.isPicture && listed?.files[index] == .init(name: file.name, isPicture: true)
                return MessageFile(file, ask: same ? asks[index] : nil)
            })
        }
        if let listed { return .known(zip(listed.files, asks).map { MessageFile($0, ask: $1) }) }
        if case .unsure(let known) = known { return .unsure(known.map { MessageFile($0) }) }
        return .count(own.files)
    }
}
