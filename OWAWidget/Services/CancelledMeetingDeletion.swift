import Foundation

/// How "Delete from calendar" went for cancelled meetings (`CalendarService.deleteCancelled`).
struct CancelledDeletionResult: Sendable {
    struct Failure: Sendable {
        let message: String
        /// A rejected password or an untrusted certificate: "Retry" is not offered, since each
        /// attempt brings an AD lockout closer.
        let stopsRetries: Bool

        init(_ error: Error) {
            message = error.localizedDescription
            stopsRetries = CalendarService.stopsRetries(error)
        }
    }

    /// Meetings asked for (a folded series counts each loaded occurrence).
    let requested: Int
    /// Of those, deleted.
    let deleted: Int
    /// Everything that left the calendar, other occurrences of a whole series included.
    let removedIDs: Set<String>
    let failure: Failure?

    var succeeded: Bool { failure == nil && deleted == requested }
}
