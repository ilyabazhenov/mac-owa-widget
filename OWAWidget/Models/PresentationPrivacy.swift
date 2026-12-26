import Foundation

/// Manual presentation mode. Read the persisted value at delivery, not when a reminder
/// is scheduled. A restart during a presentation must not make the details visible.
struct PresentationPrivacy: Equatable, Sendable {
    static let key = "presentationPrivacyEnabled"
    let enabled: Bool

    static func current(in defaults: UserDefaults = .standard) -> Self {
        Self(enabled: defaults.bool(forKey: key))
    }

    var permitsInteraction: Bool { !enabled }

    func visibleText(_ text: String) -> String { enabled ? "" : text }

    var permitsNotifications: Bool { !enabled }

    func title(_ text: String, placeholder: String) -> String {
        enabled ? placeholder : text
    }
}
