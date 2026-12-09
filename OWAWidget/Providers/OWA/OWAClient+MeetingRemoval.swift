import Foundation

extension OWAClient {
    /// Cancels, declines or deletes one meeting (an occurrence id affects that occurrence only).
    ///
    /// OWA JSON first, EWS SOAP when the server refuses it (`preferringOWA`). A dropped
    /// connection may be resent: the item can be cancelled, declined or deleted once, so a repeat
    /// can only fail. A stale `ChangeKey` is not retried without it, unlike RSVP: the user
    /// confirmed the version they saw, and a meeting the organizer has changed since deserves a
    /// second look.
    func removeMeeting(itemId: String, changeKey: String?, mode: MeetingRemovalMode, message: String) async throws {
        try await preferringOWA("Meeting remove") {
            guard let request = OWAMeetingRemovalPayload.json(
                itemId: itemId, changeKey: changeKey, mode: mode, message: message, timeZoneID: windowsTimezoneID()
            ) else {
                // Declining is answering: OWA's own request, the organizer told.
                try await respondToCalendarEvent(
                    itemID: itemId, changeKey: changeKey, series: false, action: .decline, notes: message, sendResponse: true
                )
                return
            }
            _ = try await owaChangeCall(
                action: request.action, payload: request.payload, mayRepeat: true,
                note: "removeMeeting mode=\(mode.rawValue)", area: "Meeting"
            )
        } ews: {
            _ = try await ewsCall(
                action: OWAMeetingRemovalPayload.action(for: mode),
                soap: OWAMeetingRemovalPayload.soap(itemId: itemId, changeKey: changeKey, mode: mode, message: message),
                mayRepeat: true,
                note: "removeMeeting mode=\(mode.rawValue)",
                area: "Meeting"
            )
        }
    }
}
