import SwiftUI

/// Numbered lines in a fixed-width font, in the colours the computer sends.
struct CodeView: View {
    let lines: [[CodeRun]]
    var wraps = true
    /// "Add to chat" for the line with this number; `nil` leaves the item out.
    var onAdd: ((Int) -> Void)?
    @State private var places = LinePlaces()

    var body: some View {
        Group {
            if wraps {
                rows
            } else {
                ScrollView(.horizontal, showsIndicators: false) { rows }
            }
        }
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Tone.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var rows: some View {
        let digits = max(2, String(lines.count).count)
        return LazyVStack(alignment: .leading, spacing: 5) {
            ForEach(Array(lines.enumerated()), id: \.offset) { index, runs in
                HStack(alignment: .top, spacing: 12) {
                    Text(String(index + 1).leftPadded(digits)).type(.codeSmall, Tone.muted).fixedSize().accessibilityHidden(true)
                    Text(Self.line(runs)).type(.codeSmall).textSelection(.enabled)
                        .fixedSize(horizontal: !wraps, vertical: true)
                }
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(LinePlaces.space)) } action: { places.frames[index] = $0 }
            }
        }
        .coordinateSpace(.named(LinePlaces.space))
        .background {
            SelectionPlace { selected, marker in
                let at = selected.view.convert(selected.view.bounds, to: marker).midY
                guard let onAdd, let index = places.line(at: at, reading: selected.all, of: lines) else { return nil }
                return { onAdd(index + 1) }
            }
            .accessibilityHidden(true)
        }
        .padding(.horizontal, 12)
    }

    static func line(_ runs: [CodeRun]) -> AttributedString {
        var line = AttributedString()
        for run in runs {
            var piece = AttributedString(run.text)
            if let color = run.color { piece.foregroundColor = Color(hex: color) }
            line += piece
        }
        // An empty line still takes its height.
        return line.characters.isEmpty ? AttributedString(" ") : line
    }
}

/// Where the lines of a file are, to tell which one a selection is in: many read the same ("}"). Not observed, as nothing
/// is drawn from it.
final class LinePlaces {
    static let space = "code-lines"
    var frames: [Int: CGRect] = [:]

    /// The line that reads `text`, nearest to `y`. A line that is off screen may have an old place, but not the same words there.
    func line(at y: CGFloat, reading text: String, of lines: [[CodeRun]]) -> Int? {
        frames.filter { lines.indices.contains($0.key) && lines[$0.key].map(\.text).joined() == text }
            .min { abs($0.value.midY - y) < abs($1.value.midY - y) }?.key
    }
}

private extension String {
    func leftPadded(_ width: Int) -> String { String(repeating: " ", count: max(0, width - count)) + self }
}
