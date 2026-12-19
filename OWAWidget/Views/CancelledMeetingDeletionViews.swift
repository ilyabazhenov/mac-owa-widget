import SwiftUI

/// "Delete from calendar" in the card of a cancelled meeting, in place of the answer buttons.
///
/// No question first: nobody gets an email, and the meeting stays in "Deleted Items". A series
/// whose loaded occurrences are all cancelled goes as a whole (`CalendarService.deleteCancelled`).
struct DeleteCancelledMeetingView: View {
    let event: CalendarEvent
    /// The meeting has left the calendar: the card closes.
    var onDeleted: () -> Void = {}

    @EnvironmentObject private var calendarService: CalendarService
    @EnvironmentObject private var localization: LocalizationService
    @State private var isDeleting = false
    @State private var failure: CancelledDeletionResult.Failure?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !event.isOrganizer {
                Label(localization.tr("meeting.cancelled.banner"), systemImage: "xmark.circle")
                    .font(.app(.footnote))
                    .foregroundStyle(.red)
            }
            if failure?.stopsRetries != true {
                CancelledDeleteButton(
                    title: isDeleting ? localization.tr("meeting.cancelled.deleting")
                        : failure == nil ? localization.tr("meeting.cancelled.delete") : localization.tr("meeting.cancelled.retry"),
                    isDeleting: isDeleting,
                    action: delete
                )
                .help(localization.tr("meeting.cancelled.delete.help"))
            }
            if let failure {
                Label(localization.tr("meeting.cancelled.delete.failed", failure.message), systemImage: "exclamationmark.circle.fill")
                    .font(.app(.caption))
                    .foregroundStyle(.red)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func delete() {
        guard !isDeleting else { return }
        isDeleting = true
        failure = nil
        Task { @MainActor in
            let outcome = await calendarService.deleteCancelled([event])
            isDeleting = false
            if let failed = outcome.failure {
                failure = failed
            } else {
                onDeleted()
            }
        }
    }
}

/// The red "trash" button shared by the card and the confirmation window.
struct CancelledDeleteButton: View {
    let title: String
    let isDeleting: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if isDeleting {
                    ProgressView()
                        .controlSize(.mini)
                        .frame(width: 10, height: 10)
                } else {
                    Image(systemName: "trash")
                        .font(.app(.footnote))
                }
                Text(title)
                    .font(.app(.footnote, weight: .medium))
                    .lineLimit(1)
            }
            .foregroundStyle(isDeleting ? Color.secondary : Color.red)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Color(nsColor: .controlBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay {
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isDeleting)
        .accessibilityLabel(title)
    }
}

/// "Delete all cancelled (N)…": asks first, with the list, since what goes may not be on screen
/// (the loaded window runs a week back and a month ahead). Only meetings Exchange marks as
/// cancelled; a series whose loaded occurrences are all cancelled is one line.
@MainActor
enum CancelledBulkDeletion {
    static func confirmAndDelete(service: CalendarService, localization: LocalizationService) {
        let targets = service.deletableCancelledEvents
        guard !targets.isEmpty else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = localization.tr("meeting.cancelled.delete.all.title", targets.count)
        alert.informativeText = lines(targets, service: service, localization: localization).joined(separator: "\n")
            + "\n\n" + localization.tr("meeting.cancelled.delete.all.note")
        let delete = alert.addButton(withTitle: localization.tr("meeting.cancelled.delete.all.confirm", targets.count))
        delete.hasDestructiveAction = true
        alert.addButton(withTitle: localization.tr("meeting.cancelled.delete.all.keep"))
        // Return keeps them: a destructive default is too easy to hit.
        delete.keyEquivalent = ""
        alert.buttons[1].keyEquivalent = "\r"
        NSApp.activate(ignoringOtherApps: true)
        guard PopoverCompanion.runModal(alert) == .alertFirstButtonReturn else { return }
        Task { @MainActor in
            report(await service.deleteCancelled(targets), localization: localization)
        }
    }

    /// Deletes one meeting from a place with no room for an error line (the menu, the trash),
    /// and says so in an alert when it fails.
    static func deleteOne(_ event: CalendarEvent, service: CalendarService, localization: LocalizationService) async {
        report(await service.deleteCancelled([event]), localization: localization)
    }

    static func report(_ outcome: CancelledDeletionResult, localization: LocalizationService) {
        guard let failure = outcome.failure else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        if outcome.requested > 1 {
            alert.messageText = localization.tr("meeting.cancelled.deleted.part", outcome.deleted, outcome.requested)
            alert.informativeText = localization.tr("meeting.cancelled.delete.failed", failure.message)
        } else {
            alert.messageText = localization.tr("meeting.cancelled.delete.failed", failure.message)
        }
        NSApp.activate(ignoringOtherApps: true)
        PopoverCompanion.runModal(alert)
    }

    /// One line per meeting, a series with every loaded occurrence cancelled as one; at most 12.
    static func lines(_ targets: [CalendarEvent], service: CalendarService, localization: LocalizationService) -> [String] {
        var seenSeries = Set<String>()
        var lines: [String] = []
        for event in targets {
            if let series = event.seriesID {
                let key = "\(event.accountID)|\(series)"
                let loaded = service.events.filter { $0.accountID == event.accountID && $0.seriesID == series }
                if loaded.count > 1, loaded.allSatisfy(\.isCancelled) {
                    guard seenSeries.insert(key).inserted else { continue }
                    lines.append(localization.tr("meeting.cancelled.series", event.title) + " — " + InvitationLabel.when(event, localization: localization))
                    continue
                }
            }
            lines.append(event.title + " — " + InvitationLabel.when(event, localization: localization))
        }
        let limit = 12
        guard lines.count > limit else { return lines }
        return Array(lines.prefix(limit)) + ["… +\(lines.count - limit)"]
    }
}

/// The trash on a cancelled meeting in the timeline and the list, shown under the pointer.
struct CancelledTrashButton: View {
    let event: CalendarEvent
    var compact = false

    @EnvironmentObject private var calendarService: CalendarService
    @EnvironmentObject private var localization: LocalizationService
    @State private var isDeleting = false

    var body: some View {
        Button {
            guard !isDeleting else { return }
            isDeleting = true
            Task { @MainActor in
                await CancelledBulkDeletion.deleteOne(event, service: calendarService, localization: localization)
                isDeleting = false
            }
        } label: {
            Group {
                if isDeleting {
                    ProgressView().controlSize(.mini)
                } else {
                    Image(systemName: "trash")
                        .font(.app(compact ? .caption : .footnote))
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: 18, height: 16)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isDeleting)
        .help(localization.tr("meeting.cancelled.delete") + ". " + localization.tr("meeting.cancelled.delete.help"))
        .accessibilityLabel(localization.tr("meeting.cancelled.delete"))
    }
}
