import SwiftUI

public extension View {
    /// Covers the view with the loading screen of a cold start while `status` is not `nil`, then fades it away.
    /// The view is there underneath the whole time, so it loads as it would without the cover.
    func launchCover(_ status: String?) -> some View {
        accessibilityHidden(status != nil)
            .overlay {
                ZStack {
                    if let status { LaunchScreen(status: status).transition(.opacity) }
                }
                .animation(.easeOut(duration: LaunchScreen.fade), value: status != nil)
            }
    }
}

/// The loading screen: the mark, the name and what is being waited for, over a dim tilted wall of Monos. It takes over
/// from iOS's static launch screen (`UILaunchScreen`: the same colour, the same mark in the middle of the screen).
struct LaunchScreen: View {
    static let fade = 0.25
    /// The colour of the static launch screen (asset `LaunchBackground`): that one cannot follow the picked theme.
    static let background = Color(hex: 0x131313)
    /// The side of the mark, as the image `LaunchMark`.
    static let mark: CGFloat = 96

    let status: String

    var body: some View {
        GeometryReader { screen in
            VStack(spacing: 0) {
                // Puts the mark in the middle; gives way first where large text needs the room.
                Color.clear.frame(maxHeight: max(0, (screen.size.height - Self.mark) / 2)).layoutPriority(1)
                VStack(spacing: 0) {
                    MascotShape(.ghost).fill(MonoLook.yellow).frame(width: Self.mark, height: Self.mark)
                    Text("zptah").type(.display).padding(.top, 20)
                    Text("Your Monos, in your pocket").type(.labelRegular, Tone.muted).padding(.top, 6)
                }
                .layoutPriority(2)
                Spacer(minLength: 12)
                VStack(spacing: 10) {
                    Spinner(size: 22).foregroundStyle(Tone.muted)
                    Text(status).type(.meta, Tone.muted)
                }
                .layoutPriority(2)
                .padding(.bottom, min(56, screen.size.height * 0.06))
            }
            .multilineTextAlignment(.center)
            .minimumScaleFactor(0.6)
            .padding(.horizontal, 24)
            .frame(width: screen.size.width, height: screen.size.height)
            // Behind, so that the wall, which is larger than the screen, has no say in the layout.
            .background {
                ZStack {
                    MonoWall(screen: screen.size)
                    // Darker behind the words.
                    RadialGradient(colors: [Self.background.opacity(0.92), Self.background.opacity(0)], center: .center, startRadius: 40, endRadius: 260)
                }
                .frame(width: screen.size.width, height: screen.size.height)
                .clipped()
            }
        }
        .background(Self.background)
        .ignoresSafeArea()
        .dynamicTypeSize(...DynamicTypeSize.accessibility3)
        // One sentence for VoiceOver, and nothing behind it.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("zptah. \(status).")
        .accessibilityAddTraits(.isModal)
        .accessibilityIdentifier("launch-screen")
    }
}

/// Large tiles of Monos in a tilted grid. Drawn once; the drift only moves the finished layer.
private struct MonoWall: View {
    let screen: CGSize
    @State private var drifted = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let tile: CGFloat = 112
    private static let gap: CGFloat = 14
    private static let drift: CGFloat = 40
    private static let colors = [MonoLook.blue, MonoLook.red, MonoLook.yellow, MonoLook.green, MonoLook.pink,
                                 MonoLook.purple, MonoLook.teal, MonoLook.orange, MonoLook.violet]

    var body: some View {
        // Wide enough that no corner shows when tilted and drifted.
        let side = (hypot(screen.width, screen.height) + 2 * Self.drift).rounded(.up)
        Canvas { context, size in
            let step = Self.tile + Self.gap
            let shapes = Mascot.allCases.map(MascotShape.init)
            let count = Int(size.width / step) + 2
            for row in 0..<count {
                for column in 0..<count {
                    let shift = row.isMultiple(of: 2) ? 0 : -step / 2
                    let frame = CGRect(x: CGFloat(column) * step + shift, y: CGFloat(row) * step, width: Self.tile, height: Self.tile)
                    let color = Self.colors[(column * 2 + row * 5) % Self.colors.count]
                    context.fill(Path(roundedRect: frame, cornerRadius: 24), with: .color(color.opacity(0.35)))
                    context.fill(shapes[(column + row * 3) % shapes.count].path(in: frame.insetBy(dx: 18, dy: 18)), with: .color(color))
                }
            }
        }
        .frame(width: side, height: side)
        .offset(y: drifted ? -Self.drift : 0)
        .rotationEffect(.degrees(-14))
        .opacity(0.13)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.linear(duration: 20)) { drifted = true }
        }
        .accessibilityHidden(true)
    }
}
