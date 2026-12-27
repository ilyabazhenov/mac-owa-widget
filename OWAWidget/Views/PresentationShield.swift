import SwiftUI

/// Keep drafts and window geometry alive under the cover. Do not rely on window capture
/// exclusions: the actual view must not display sensitive text while sharing.
private struct PresentationShield: ViewModifier {
    @AppStorage(PresentationPrivacy.key) private var enabled = false

    func body(content: Content) -> some View {
        content
            .opacity(enabled ? 0 : 1)
            .disabled(enabled)
            .allowsHitTesting(!enabled)
            .accessibilityHidden(enabled)
            .overlay {
                if enabled {
                    ZStack {
                        Color(nsColor: .windowBackgroundColor).ignoresSafeArea()
                        Label(LocalizationService().tr("privacy.hidden"), systemImage: "eye.slash.fill")
                            .font(.headline)
                            .padding(12)
                    }
                }
            }
            .transaction { if enabled { $0.animation = nil } }
    }
}

extension View {
    func presentationShield() -> some View { modifier(PresentationShield()) }
}
