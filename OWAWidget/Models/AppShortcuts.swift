import Foundation
import KeyboardShortcuts

extension KeyboardShortcuts.Name {
    static let createMeeting = Self("createMeeting", default: .init(.n, modifiers: [.control, .option]))
    static let joinMeeting = Self("joinMeeting", default: .init(.j, modifiers: [.control, .option]))
    static let commandPalette = Self("commandPalette", default: .init(.k, modifiers: [.control, .option]))
    static let openMail = Self("openMail", default: .init(.m, modifiers: [.control, .option]))
}

extension Notification.Name {
    static let openCreateMeetingShortcut = Notification.Name("openCreateMeetingShortcut")
    static let openBlankMessage = Notification.Name("OWAWidget.openBlankMessage")
    static let toggleCommandPalette = Notification.Name("toggleCommandPalette")
    static let openMailShortcut = Notification.Name("openMailShortcut")
}
