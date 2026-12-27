import SwiftUI

/// The floating tab bar of Home, Sessions, Inbox and Settings.
struct FloatingTabBar: View {
    @Binding var selection: AppStore.Tab
    /// The text of the Inbox badge.
    let badge: String?
    /// The tab that is already open was tapped: go back to its top.
    let onReselect: (AppStore.Tab) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 0) {
            ForEach(AppStore.Tab.allCases, id: \.self) { tab in
                Button {
                    if selection == tab {
                        onReselect(tab)
                    } else {
                        Haptics.play(.tabChange)
                        selection = tab
                    }
                } label: {
                    TabLabel(tab: tab, badge: tab == .inbox ? badge : nil, isSelected: selection == tab)
                }
                .buttonStyle(TabButtonStyle(isSelected: selection == tab))
                .accessibilityLabel(tab.title)
                .accessibilityValue(tab == .inbox && badge != nil ? "\(badge ?? "") waiting" : "")
                .accessibilityAddTraits(selection == tab ? [.isSelected] : [])
                .accessibilityShowsLargeContentViewer { Text(tab.title) }
            }
        }
        .background { TabDrop(index: AppStore.Tab.allCases.firstIndex(of: selection) ?? 0, count: AppStore.Tab.allCases.count) }
        .padding(4)
        .frame(height: Metric.tabBarHeight)
        .frame(maxWidth: 480)
        .glass(Capsule(), elevation: .bar)
        // The bar keeps its size: at larger text sizes a long press shows the label big.
        .dynamicTypeSize(...DynamicTypeSize.large)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isTabBar)
        .padding(.horizontal, Metric.margin)
        .padding(.bottom, Metric.tabBarBottom)
    }

    private struct TabLabel: View {
        let tab: AppStore.Tab
        let badge: String?
        let isSelected: Bool
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            VStack(spacing: 3) {
                Icon(tab.icon, size: 24)
                    .overlay(alignment: .topLeading) {
                        if let badge {
                            // Grows to the right from the top right of the icon.
                            Text(badge)
                                .type(.micro, Tone.onBadge)
                                .padding(.horizontal, 5.5)
                                .padding(.vertical, 1)
                                .background(Tone.badge, in: Capsule())
                                .fixedSize()
                                .offset(x: 13, y: -4)
                        }
                    }
                Text(tab.title).type(.micro, isSelected ? Tone.accent : Tone.text)
            }
            .foregroundStyle(isSelected ? Tone.accent : Tone.text)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Capsule())
            .animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: isSelected)
        }
    }

    private struct TabButtonStyle: ButtonStyle {
        let isSelected: Bool

        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .background(!isSelected && configuration.isPressed ? Tone.glassPressed : .clear, in: Capsule())
                .sinks(configuration.isPressed)
        }
    }
}

/// The highlight of the open tab: one shape that slides to the next, drawn out on the way like a drop. Its place comes
/// from the open tab alone, so taps in quick succession only change where it is heading.
private struct TabDrop: View {
    let index: Int
    let count: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { space in
            let width = space.size.width / CGFloat(count)
            drop
                .frame(width: width, height: space.size.height)
                .offset(x: width * CGFloat(index))
                .animation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.82), value: index)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    @ViewBuilder private var drop: some View {
        let shape = Capsule().fill(Tone.glassSelected)
        if reduceMotion {
            shape
        } else {
            shape.keyframeAnimator(initialValue: CGFloat(0), trigger: index) { content, stretch in
                content.scaleEffect(x: 1 + stretch, y: 1 - stretch * 0.6)
            } keyframes: { _ in
                CubicKeyframe(0.2, duration: 0.12)
                SpringKeyframe(0, duration: 0.3)
            }
        }
    }
}

extension AppStore.Tab {
    var title: String {
        switch self {
        case .home: "Home"
        case .sessions: "Sessions"
        case .inbox: "Inbox"
        case .settings: "Settings"
        }
    }

    var icon: IconName {
        switch self {
        case .home: .home
        case .sessions: .terminal
        case .inbox: .inbox
        case .settings: .settings
        }
    }
}
