import SwiftUI

/// The message box: one glass capsule that grows with the text and moves up with the keyboard. With files, or while
/// typing where the model is known, it opens into a card with the model and access under the words.
struct Composer: View {
    @Binding var text: String
    let placeholder: String
    let isWorking: Bool
    let canSend: Bool
    /// Why nothing can be sent now; replaces the box.
    let blocked: String?
    /// The wait is for a cloud instance: the box keeps its send button, off.
    var blockedByCloud = false
    var attachments: [ComposerAttachment] = []
    /// How many more are being read, and giving up on them.
    var reading = 0
    var onStopReading: () -> Void = {}
    /// What the chat runs with; `nil` hides the two buttons.
    var model: String?
    var access: String?
    let onSend: () -> Void
    let onStop: () -> Void
    let onAttach: () -> Void
    /// `nil` hides the microphone.
    var onDictate: (() -> Void)?
    var onModel: () -> Void = {}
    var onRemove: (ComposerAttachment) -> Void = { _ in }
    /// `nil` when the chat takes no files: Paste is then for words only.
    var onPastePictures: (([NSItemProvider]) -> Void)?
    var focus: Binding<Bool>
    @ScaledMetric(relativeTo: .body) private var textScale: CGFloat = 1
    /// The attached picture that is open full screen.
    @State private var previewed: ComposerAttachment?
    /// The keyboard was up when the picture was opened, so it comes back.
    @State private var typedBeforePreview = false

    private var expanded: Bool { blocked == nil && (!attachments.isEmpty || focus.wrappedValue && model != nil) }

    var body: some View {
        Group {
            if let blocked {
                HStack(spacing: 10) {
                    Icon(blockedByCloud ? .wifiOff : .lock)
                    Text(blocked).type(blockedByCloud ? .body : .labelRegular, Tone.soft)
                    Spacer(minLength: 0)
                    if blockedByCloud {
                        Icon(.arrowUp, size: 18).frame(width: 36, height: 36).background(Tone.raised, in: Circle()).padding(.trailing, -8).accessibilityHidden(true)
                    }
                }
                .foregroundStyle(Tone.muted)
                .padding(.horizontal, 16)
                .frame(minHeight: 52)
                .accessibilityElement(children: .combine)
            } else {
                // One layout for both shapes, so the field keeps the keyboard when the box opens.
                VStack(alignment: .leading, spacing: 0) {
                    if reading > 0 { readingRow }
                    if !attachments.isEmpty { files }
                    HStack(alignment: .bottom, spacing: 0) {
                        if !expanded { sideButton(.add, "Add", width: 48, action: onAttach) }
                        field
                        if !expanded { trailing(micWidth: 48) }
                    }
                    .frame(minHeight: expanded ? 0 : 52)
                    if expanded { controls }
                }
            }
        }
        .glass(RoundedRectangle(cornerRadius: 26, style: .continuous), elevation: .bar)
        .padding(.horizontal, expanded ? 12 : Metric.margin)
        .fullScreenCover(item: $previewed, onDismiss: { if typedBeforePreview { focus.wrappedValue = true } }) { file in
            AttachmentPreview(files: attachments.filter(\.isImage), shown: file.id, onRemove: { file in
                previewed = nil
                onRemove(file)
            }, onClose: { previewed = nil })
        }
    }

    private func preview(_ file: ComposerAttachment) {
        typedBeforePreview = focus.wrappedValue
        focus.wrappedValue = false
        previewed = file
    }

    private var field: some View {
        let style = TypeStyle.body
        let size = style.size * textScale
        let extra = max(0, style.lineHeight * textScale - style.naturalLineHeight(at: size))
        let padding = EdgeInsets(
            top: expanded ? (attachments.isEmpty ? 14.5 : 12.5) : 14.5, leading: expanded ? 17 : 2,
            bottom: expanded ? 12.5 : 14.5, trailing: expanded ? 17 : 0)
        return ZStack(alignment: .topLeading) {
            if text.isEmpty {
                Text(placeholder).type(style, Tone.soft).padding(padding).accessibilityHidden(true)
            }
            ComposerTextView(
                text: $text, label: placeholder, focus: focus, size: size,
                insets: UIEdgeInsets(top: padding.top + extra / 2, left: padding.leading, bottom: padding.bottom + extra / 2, right: padding.trailing),
                lineSpacing: extra, onPastePictures: onPastePictures)
        }
    }

    private var readingRow: some View {
        HStack(spacing: 8) {
            Spinner(size: 16).foregroundStyle(Tone.accent)
            Text(reading == 1 ? "Reading the file…" : "Reading \(reading) files…").type(.labelRegular)
            Spacer(minLength: 0)
            Button(action: onStopReading) { Icon(.close, size: 14).foregroundStyle(Tone.muted).frame(width: 44, height: 44).contentShape(Rectangle()) }
                .buttonStyle(PressableStyle())
                .accessibilityLabel("Stop reading")
        }
        .padding(.leading, 17)
        .padding(.trailing, 4)
        .padding(.top, 4)
        .accessibilityElement(children: .contain)
        .onAppear { AccessibilityNotification.Announcement("Reading the file").post() }
    }

    private var files: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(attachments) { file in
                    HStack(spacing: 8) {
                        if file.isImage {
                            Button { preview(file) } label: {
                                HStack(spacing: 8) {
                                    AttachmentThumbnail(file: file)
                                    name(file)
                                }
                                .frame(height: 44)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(PressableStyle())
                            .accessibilityLabel("Picture \(file.name)")
                            .accessibilityHint("Shows it full screen")
                        } else {
                            Icon(.file, size: 18).foregroundStyle(Tone.soft)
                            name(file)
                        }
                        Button { onRemove(file) } label: {
                            Icon(.close, size: 14).foregroundStyle(Tone.muted).frame(width: 24, height: 44).contentShape(Rectangle())
                        }
                        .buttonStyle(PressableStyle())
                        .accessibilityLabel("Remove \(file.name)")
                    }
                    .padding(.leading, file.isImage ? 6 : 10)
                    .padding(.trailing, 5)
                    .frame(height: 44)
                    .background(Tone.raised, in: RoundedRectangle(cornerRadius: Metric.wellRadius, style: .continuous))
                }
            }
            .padding(.horizontal, 14)
        }
        .padding(.top, 14)
    }

    private func name(_ file: ComposerAttachment) -> some View {
        Text(file.name).type(.labelRegular).lineLimit(1).truncationMode(.middle).frame(maxWidth: 160).fixedSize()
    }

    private var controls: some View {
        HStack(spacing: 6) {
            sideButton(.add, "Add", width: 36, height: 36, action: onAttach)
            if let model {
                Button(action: onModel) {
                    HStack(spacing: 4) {
                        Text(model).type(.metaMedium).lineLimit(1)
                        Icon(.chevronDown, size: 14).foregroundStyle(Tone.muted)
                    }
                    .padding(.leading, 12)
                    .padding(.trailing, 10)
                    .frame(height: 32)
                    .background(Tone.raised, in: Capsule())
                }
                .buttonStyle(PressableStyle())
                .layoutPriority(1)
                .accessibilityLabel("Model, \(model)")
            }
            if let access {
                Button(action: onModel) {
                    HStack(spacing: 4) {
                        Icon(.shield, size: 14)
                        Text(access).type(.metaMedium).lineLimit(1).fixedSize()
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 32)
                    .background(Tone.raised, in: Capsule())
                }
                .buttonStyle(PressableStyle())
                .accessibilityLabel("Access, \(access)")
            }
            trailing(micWidth: 36, height: 36)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .padding(.leading, 8)
        .padding(.trailing, 2)
        .padding(.bottom, 10)
    }

    private func trailing(micWidth: CGFloat, height: CGFloat = 52) -> some View {
        HStack(alignment: .bottom, spacing: 0) {
            if let onDictate { sideButton(.mic, "Dictate", width: micWidth, height: height, action: onDictate) }
            let stops = isWorking && !canSend
            Button(action: stops ? onStop : onSend) {
                Icon(stops ? .stop : .arrowUp, size: 20)
                    .foregroundStyle(stops || canSend ? Tone.inverse : Tone.muted)
                    .frame(width: 36, height: 36)
                    .background(stops || canSend ? Tone.inverseSurface : Tone.raised, in: Circle())
                    .frame(width: 48, height: height)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressableStyle())
            .disabled(!stops && !canSend)
            .accessibilityLabel(stops ? "Stop" : "Send")
            .padding(.trailing, 2)
        }
        // The buttons are of a fixed size: their icons stop growing where they still fit them.
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    private func sideButton(_ icon: IconName, _ label: String, width: CGFloat, height: CGFloat = 52, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Icon(icon).foregroundStyle(Tone.soft).frame(width: width, height: height).contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .accessibilityLabel(label)
    }
}
