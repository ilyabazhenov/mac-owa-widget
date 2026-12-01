import SwiftUI

/// Text clamped to a few lines that can still be selected and copied.
///
/// SwiftUI on macOS selects text through an AppKit field laid over the `Text`, and that field
/// knows nothing about `lineLimit`: a click on clamped text unfolds every line on top of the views
/// below, while the layout still holds `lineLimit` lines (a forty-name "To" line of an invitation
/// spilled over the meeting box under it). So text that does not fit its lines is not selectable;
/// a button under it shows it in full, and text shown in full selects as usual.
///
/// Callers must not wrap it in `.textSelection(.enabled)`: that would bring the overflow back.
struct ClampedSelectableText: View {
    /// Clamped one by one ("To", "Cc", "Bcc"), unfolded by one button.
    let paragraphs: [String]
    let lineLimit: Int
    var truncationMode: Text.TruncationMode = .tail
    var spacing: CGFloat = 1
    let localization: LocalizationService

    @State private var isExpanded = false
    /// Indices of the paragraphs that do not fit their lines at the current width.
    @State private var truncated: Set<Int> = []

    var body: some View {
        VStack(alignment: .leading, spacing: spacing) {
            ForEach(paragraphs.indices, id: \.self) { index in
                if isExpanded {
                    Text(paragraphs[index])
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                } else {
                    clamped(index)
                }
            }
            if isExpanded || !truncated.isEmpty {
                let key = isExpanded ? "text.clamped.collapse" : "text.clamped.expand"
                Button(localization.tr(key)) { isExpanded.toggle() }
                    .buttonStyle(.link)
                    .font(.app(.footnote))
                    // Callers dim their text with `.secondary`, which would grey the link out too.
                    .foregroundStyle(Color.accentColor)
                    .accessibilityLabel(localization.tr(key))
            }
        }
        .onPreferenceChange(TruncatedParagraphsKey.self) { truncated = $0 }
    }

    private func clamped(_ index: Int) -> some View {
        Text(paragraphs[index])
            .lineLimit(lineLimit)
            .truncationMode(truncationMode)
            .modifier(SelectableUnless(truncated: truncated.contains(index)))
            .background(GeometryReader { shown in
                // The whole paragraph at the same width, measured and never drawn.
                Text(paragraphs[index])
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.disabled)
                    .hidden()
                    .background(GeometryReader { full in
                        Color.clear.preference(
                            key: TruncatedParagraphsKey.self,
                            value: full.size.height > shown.size.height + 0.5 ? [index] : []
                        )
                    })
            })
    }
}

/// `textSelection` takes a different type for on and off, so the choice needs a builder.
private struct SelectableUnless: ViewModifier {
    let truncated: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if truncated {
            content.textSelection(.disabled)
        } else {
            content.textSelection(.enabled)
        }
    }
}

private struct TruncatedParagraphsKey: PreferenceKey {
    static let defaultValue: Set<Int> = []

    static func reduce(value: inout Set<Int>, nextValue: () -> Set<Int>) {
        value.formUnion(nextValue())
    }
}
