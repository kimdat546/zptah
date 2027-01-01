import AVKit
import SwiftUI

/// A video or a recording named in a chat: fetched from the computer, played, shared.
struct MediaScreen: View {
    let store: AppStore
    let ref: FileRef
    @State private var model = MediaModel()
    @State private var mobileData = false

    private var type: MediaType { MediaType.of(ref.path) ?? MediaType(kind: .video, playable: true) }
    private var noun: String { type.kind == .video ? "video" : "recording" }

    var body: some View {
        Page(title: HiddenText.name(ref.name), subtitle: subtitle, action: model.file.map { file in (.download, "Share or save this \(noun)", { share(file) }) }) {
            switch model.phase {
            case .preparing:
                waiting("\(store.computer.name) is preparing the \(noun)…", progress: nil)
            case .downloading(let received, let total):
                waiting("\(Format.bytes(received)) of \(Format.bytes(total))", progress: total > 0 ? Double(received) / Double(total) : nil)
            case .opening:
                waiting("Opening…", progress: 1)
            case .ready(let file):
                VStack(spacing: 14) {
                    MediaPlayer(url: file.url, isAudio: type.kind == .audio) { model.couldNotPlay() }
                        .frame(maxWidth: .infinity)
                        .frame(height: type.kind == .video ? 420 : 200)
                        .clipShape(RoundedRectangle(cornerRadius: 16))
                        .accessibilityLabel("\(noun.capitalized) player, \(HiddenText.name(ref.name))")
                    shareButton(file)
                }
            case .unplayable(let file):
                VStack(spacing: 28) {
                    EmptyState(icon: .warning, title: "Cannot play here", message: "This iPhone cannot play this \(noun). Share it to an app that can, or watch it on \(store.computer.name).")
                        .padding(.top, 60)
                    shareButton(file)
                }
            case .cancelled:
                VStack(spacing: 28) {
                    EmptyState(icon: .file, title: "Download cancelled", message: "Nothing was kept on this iPhone.").padding(.top, 60)
                    Button("Download again", action: start).buttonStyle(PillButtonStyle())
                }
            case .failed(let failure):
                problem(failure)
            }
        }
        .onAppear {
            mobileData = store.mediaBackend?.onMobileData ?? false
            if !model.started { start() }
        }
        // Full screen and the share sheet also take the page off screen: only leaving it deletes the file.
        .onDisappear { if !store.path.contains(.transcript(.media(ref))) { model.close() } }
    }

    private var subtitle: String? {
        let folder = ProjectPath.folder(ref.path)
        let parts = [folder.isEmpty ? nil : HiddenText.name(folder), model.size.map { Format.bytes($0) }].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private func start() { model.start(ref, backend: store.mediaBackend, online: store.computer.status == .online) }

    private func share(_ file: MediaFile) { ImageScreen.share(file.url, keeps: true) }

    private func shareButton(_ file: MediaFile) -> some View {
        Button("Share or save") { share(file) }.buttonStyle(PillButtonStyle(variant: .secondary))
    }

    private func waiting(_ words: String, progress: Double?) -> some View {
        VStack(spacing: 16) {
            if let progress {
                ProgressView(value: min(1, max(0, progress)))
                    .tint(Tone.accent)
                    .accessibilityLabel("Downloading the \(noun)")
            } else {
                Spinner(size: 28).foregroundStyle(Tone.muted).accessibilityLabel("Preparing the \(noun)")
            }
            Text(words).type(.body, Tone.muted).multilineTextAlignment(.center)
            if mobileData {
                Text(model.size.map { "Using mobile data: \(Format.bytes($0))" } ?? "You are on mobile data.")
                    .type(.metaMedium, Tone.warning)
                    .multilineTextAlignment(.center)
            }
            if !type.playable {
                Text("This iPhone cannot play this kind of \(noun). You can share it once it is here.").type(.metaMedium, Tone.muted).multilineTextAlignment(.center)
            }
            Button("Cancel") { model.cancel() }.buttonStyle(PillButtonStyle(variant: .secondary, fillsWidth: false)).padding(.top, 8)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 100)
    }

    private func problem(_ failure: MediaFailure) -> some View {
        VStack(spacing: 28) {
            EmptyState(icon: .file, title: title(failure), message: message(failure)).padding(.top, 60)
            VStack(spacing: 10) {
                if failure.canRetry { Button("Try again", action: start).buttonStyle(PillButtonStyle()) }
                Button("Copy path") {
                    UIPasteboard.general.string = ref.path
                    store.toast = "Copied"
                }
                .buttonStyle(PillButtonStyle(variant: .secondary))
            }
        }
    }

    private func title(_ failure: MediaFailure) -> String {
        switch failure {
        case .tooLarge: "Too large for the phone"
        case .missing: "File not found"
        case .outside: "Outside the shared projects"
        case .hidden: "Hidden by zptah"
        case .offline: "\(store.computer.name) is offline"
        case .busy: "The computer is busy"
        case .notOffered: "Update zptah on \(store.computer.name)"
        case .signedOut: "Sign in again"
        case .network: "The download failed"
        case .damaged: "The file arrived damaged"
        case .noSpace: "Not enough space"
        case .refused: "Could not open this file"
        }
    }

    private func message(_ failure: MediaFailure) -> String {
        switch failure {
        case .tooLarge: "Files over \(MediaFailure.maxBytes >> 20) MB open on the computer."
        case .missing: "It may have been moved or deleted."
        case .outside: "A phone that can only read opens files of the shared projects. Allow control on \(store.computer.name) to open this one."
        case .hidden: "Keys, tokens and other private files are not sent to the phone."
        case .offline: "Files are read from the computer."
        case .busy: "Try again in a moment."
        case .notOffered: "Its version does not send videos and recordings to a phone."
        case .signedOut: "The server did not accept this session."
        case .network: "Check the connection and try again."
        case .damaged: "It did not match what the computer sent, so it was deleted."
        case .noSpace: "Free some space on this iPhone and try again."
        case .refused(let why): why
        }
    }
}

/// The system player, with its own full screen, AirPlay and picture in picture controls.
private struct MediaPlayer: UIViewControllerRepresentable {
    let url: URL
    let isAudio: Bool
    let failed: () -> Void

    final class Coordinator {
        var watch: NSKeyValueObservation?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        // Heard with the ring switch on silent, as in any player.
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: isAudio ? .default : .moviePlayback)
        let item = AVPlayerItem(url: url)
        let controller = AVPlayerViewController()
        controller.player = AVPlayer(playerItem: item)
        controller.allowsPictureInPicturePlayback = false
        context.coordinator.watch = item.observe(\.status, options: [.initial, .new]) { item, _ in
            if item.status == .failed { Task { @MainActor in failed() } }
        }
        return controller
    }

    func updateUIViewController(_ controller: AVPlayerViewController, context: Context) {}

    static func dismantleUIViewController(_ controller: AVPlayerViewController, coordinator: Coordinator) {
        coordinator.watch = nil
        controller.player?.pause()
        controller.player = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}
