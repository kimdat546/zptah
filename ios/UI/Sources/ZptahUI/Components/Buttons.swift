import SwiftUI

/// The pill buttons: full width in a card or a sheet, or as wide as their text.
struct PillButtonStyle: PrimitiveButtonStyle {
    enum Variant { case primary, secondary, destructive, warning, ghost }

    var variant: Variant = .primary
    var height: CGFloat = 46
    var fillsWidth = true
    /// At the sides of the words: less for two buttons side by side.
    var padding: CGFloat = 18

    func makeBody(configuration: Configuration) -> some View {
        WaitingButton(configuration: configuration, style: Look(style: self))
    }

    /// Only the look, for a control that opens something by itself (a share link).
    struct Look: ButtonStyle {
        let style: PillButtonStyle
        func makeBody(configuration: Configuration) -> some View { PillButtonBody(style: style, configuration: configuration) }
    }

    private struct PillButtonBody: View {
        let style: PillButtonStyle
        let configuration: ButtonStyleConfiguration
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.isPending) private var isPending

        var body: some View {
            HStack(spacing: 8) {
                if isPending { Spinner().accessibilityLabel("Waiting") }
                configuration.label
            }
                .type(.button, foreground)
                .multilineTextAlignment(.center)
                .padding(.horizontal, style.padding)
                .padding(.vertical, 6)
                .frame(maxWidth: style.fillsWidth ? .infinity : nil, minHeight: style.height)
                .background(background, in: Capsule())
                .contentShape(Capsule())
                // Dimmed as one picture, so the words do not fade into their own button.
                .compositingGroup()
                .opacity(isPending ? 0.7 : isEnabled ? (configuration.isPressed ? 0.7 : 1) : 0.4)
                .sinks(configuration.isPressed && isEnabled && !isPending)
        }

        private var foreground: Color {
            switch style.variant {
            case .primary: Tone.inverse
            case .secondary: Tone.text
            case .destructive: Tone.danger
            case .warning: Tone.warning
            case .ghost: Tone.accent
            }
        }

        private var background: Color {
            switch style.variant {
            case .primary: Tone.inverseSurface
            case .secondary: Tone.raised
            case .destructive: Tone.dangerFill
            case .warning: Tone.warningFill
            case .ghost: .clear
            }
        }
    }
}

/// Fades a pressed row or link, which sinks a little.
struct PressableStyle: PrimitiveButtonStyle {
    func makeBody(configuration: Configuration) -> some View { WaitingButton(configuration: configuration, style: Look()) }

    private struct Look: ButtonStyle {
        @Environment(\.isPending) private var isPending

        func makeBody(configuration: Configuration) -> some View {
            configuration.label.opacity(isPending ? 0.25 : configuration.isPressed ? 0.6 : 1)
                .overlay { if isPending { Spinner().accessibilityLabel("Waiting") } }
                .sinks(configuration.isPressed && !isPending)
        }
    }
}

/// A row in a group: the pressed row lights up edge to edge.
struct RowButtonStyle: PrimitiveButtonStyle {
    func makeBody(configuration: Configuration) -> some View { WaitingButton(configuration: configuration, style: Look()) }

    /// Only the look, for a menu, which opens by itself.
    struct Look: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .sinks(configuration.isPressed, depth: .row)
                .contentShape(Rectangle())
                .background(configuration.isPressed ? Color.white.opacity(0.05) : .clear)
        }
    }
}

/// A round 44 pt button on glass: search, compose, back, info, jump to latest.
struct GlassIconButton: View {
    let icon: IconName
    let label: String
    var iconSize: CGFloat = 22
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Icon(icon, size: iconSize)
                .foregroundStyle(Tone.text)
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .frame(width: Metric.touch, height: Metric.touch)
                .contentShape(Circle())
        }
        .buttonStyle(GlassButtonStyle(shape: Circle()))
        .accessibilityLabel(label)
        .accessibilityShowsLargeContentViewer { Text(label) }
    }
}

struct GlassButtonStyle<S: InsettableShape>: PrimitiveButtonStyle {
    let shape: S

    func makeBody(configuration: Configuration) -> some View { WaitingButton(configuration: configuration, style: Look(shape: shape)) }

    private struct Look: ButtonStyle {
        let shape: S
        @Environment(\.isPending) private var isPending

        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .opacity(isPending ? 0 : 1)
                .overlay { if isPending { Spinner(size: 20).foregroundStyle(Tone.text).accessibilityLabel("Waiting") } }
                .background(configuration.isPressed ? Tone.glassPressed : .clear, in: shape)
                .glass(shape, elevation: .button)
                .sinks(configuration.isPressed)
        }
    }
}
