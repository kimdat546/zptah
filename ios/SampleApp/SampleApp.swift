import SwiftUI
import ZptahSampleData
import ZptahUI

/// The interface with invented data: no account, no network, no Rust core. A separate app with its own name and bundle
/// id, never part of the released one.
///
/// Launch arguments, for `ios/scripts/screenshots.sh`:
///   -screen home|sessions|inbox|settings|chat   what to open
///   -screen s05 … s187                          the state of one design screen
///   -scenario full|homeFrame|empty|loading|offline|readOnly
///   -longChat YES                               every chat is a long one, with earlier pages; its first turns come after
///                                               -itemsAfter ms and a page after -olderAfter ms;
///                                               -longKind live|twice|ids|tall|short|picture|photos (`SampleLongChat.kind`)
///   -measure YES                                where the box and the chat are scrolled to (`ScrollMeasure`)
///   -screen launch              the loading screen over Home, for `-launchSeconds` (default 3)
///   -launchStatus "…"           what it says it waits for
///   -hideSampleTag YES                          leaves out the "Sample data" tag, to compare with the design
///   -solidGlass YES                             the Reduce Transparency look
@main
struct SampleApp: App {
    @State private var backend = SampleApp.makeBackend()
    @State private var launching = UserDefaults.standard.string(forKey: "screen") == "launch"
    private let defaults = UserDefaults.standard
    @ObservedObject private var notifications = SampleNotifications.shared

    var body: some Scene {
        WindowGroup {
            Group {
                if let screen = defaults.string(forKey: "screen"), let page = SampleNotes.page(screen) {
                    page
                } else if let screen = defaults.string(forKey: "screen"), let standalone = SampleStandalone(screen: screen) {
                    standalone
                } else if let screen = defaults.string(forKey: "screen"), let share = SampleShareScreen(screen: screen) {
                    share
                } else if let screen = defaults.string(forKey: "screen"), let widgets = SampleWidgetScreen(screen: screen) {
                    widgets
                } else {
                    RootView(store: backend.store)
                        .launchCover(launching ? defaults.string(forKey: "launchStatus") ?? "Loading" : nil)
                }
            }
                .task {
                    let seconds = defaults.double(forKey: "launchSeconds")
                    try? await Task.sleep(for: .seconds(seconds > 0 ? seconds : 3))
                    launching = false
                }
                .environment(\.solidGlass, defaults.bool(forKey: "solidGlass"))
                .task {
                    let screen = defaults.string(forKey: "screen") ?? ""
                    if SampleNotifications.screens.contains(screen) { await SampleNotifications.shared.start(screen) }
                }
                // For the UI tests: something stops the instances while the app is away.
                .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in
                    if defaults.bool(forKey: "cloudStopsElsewhere") { backend.sampleCloudStoppedElsewhere = true }
                }
                .background(alignment: .top) {
                    if defaults.bool(forKey: "measure") { ScrollMeasure().frame(width: 1, height: 1) }
                }
                .overlay(alignment: .top) {
                    if !defaults.bool(forKey: "hideSampleTag") { SampleTag() }
                }
                .overlay(alignment: .bottom) {
                    if let outcome = notifications.outcome { Text("Action: \(outcome)").font(.footnote).accessibilityIdentifier("action-outcome") }
                }
        }
    }

    @MainActor private static func makeBackend() -> SampleBackend {
        let arguments = UserDefaults.standard
        let screen = arguments.string(forKey: "screen") ?? "home"
        let backend = SampleBackend(
            SampleBackend.Scenario(rawValue: arguments.string(forKey: "scenario") ?? "") ?? .full,
            chatsOpenAtTop: screen == "chat"
        )
        let loading = arguments.double(forKey: "cloudLoadingSeconds")
        if loading > 0 { backend.sampleCloudLoadingUntil = Date().addingTimeInterval(loading) }
        // `-answers refuse,ok -answerSeconds 5`: how the next changes go.
        backend.sampleAnswers = (arguments.string(forKey: "answers") ?? "").split(separator: ",").compactMap { SampleAnswer(rawValue: String($0)) }
        backend.sampleAnswerAfter = .milliseconds(Int(arguments.double(forKey: "answerSeconds") * 1000))
        // `-readsFail changes,changes -readsHang devices`: which reads fail (each entry once) or never end.
        backend.sampleReadsFail = (arguments.string(forKey: "readsFail") ?? "").split(separator: ",").map(String.init)
        backend.sampleReadsHang = Set((arguments.string(forKey: "readsHang") ?? "").split(separator: ",").map(String.init))
        backend.sampleMobileData = arguments.bool(forKey: "mobileData")
        backend.sampleStartLost = arguments.bool(forKey: "startLost")
        backend.sampleQueueOutcomes = (arguments.string(forKey: "queueOutcome") ?? "").split(separator: ",").compactMap { QueueOutcome(rawValue: String($0)) }
        if arguments.bool(forKey: "cloudStopsElsewhere") { backend.sampleCloudHoldsStill() }
        if arguments.bool(forKey: "longChat") {
            var long = SampleLongChat()
            if arguments.object(forKey: "itemsAfter") != nil { long.items = .milliseconds(arguments.integer(forKey: "itemsAfter")) }
            if arguments.object(forKey: "olderAfter") != nil { long.older = .milliseconds(arguments.integer(forKey: "olderAfter")) }
            long.kind = arguments.string(forKey: "longKind") ?? ""
            backend.sampleLongChat = long
        }
        if let tab = AppStore.Tab(rawValue: screen) { backend.store.tab = tab }
        if screen == "chat", let mono = backend.store.monos.first { backend.store.open(mono.chat) }
        backend.show(screen)
        // For the UI tests: what is typed and the open chat outlive the app, as on a real computer.
        if arguments.bool(forKey: "keepsWriting") {
            let disk = WritingDisk(folder: FileManager.default.temporaryDirectory.appendingPathComponent("sample-unsent", isDirectory: true))
            if arguments.bool(forKey: "startsFresh") { disk.wipe() }
            backend.store.shelf = WritingShelf(disk: disk, computer: "sample")
            if let place = backend.store.shelf.lastPlace { backend.store.goBack(to: place) }
        }
        return backend
    }
}

/// Always on screen, so a sample can never be taken for an account.
private struct SampleTag: View {
    var body: some View {
        Text("SAMPLE DATA")
            .font(.system(size: 10, weight: .bold))
            .foregroundStyle(.black)
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
            .background(.yellow, in: Capsule())
            .padding(.top, 1)
            .allowsHitTesting(false)
    }
}

#Preview("Home") { RootView(store: SampleBackend().store) }
#Preview("Offline") { RootView(store: SampleBackend(.offline).store) }
#Preview("Empty") { RootView(store: SampleBackend(.empty).store) }
#Preview("Large text") { RootView(store: SampleBackend().store).dynamicTypeSize(.accessibility2) }
