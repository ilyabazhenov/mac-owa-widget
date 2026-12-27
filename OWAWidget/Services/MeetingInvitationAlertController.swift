import AppKit
import QuartzCore
import SwiftUI
import os.log

@MainActor
protocol MeetingInvitationAlertPresenting: AnyObject {
    /// Adds alerts to the panel, showing it if needed. `events` is the calendar they came from,
    /// used to decide which rows can be answered in place.
    func present(
        _ alerts: [MeetingInvitationAlert],
        events: [CalendarEvent],
        localization: MeetingInvitationLocalization,
        sound: MeetingReminderSound
    )
    /// Brings the panel in line with the calendar: drops invitations answered elsewhere or gone
    /// from the calendar, and closes the panel once nothing is left.
    func reconcile(with events: [CalendarEvent])
    func discardAlerts(for accountID: UUID)
    func dismissAll()
}

/// Floating panel about new invitations, moved and cancelled meetings.
///
/// Unlike the meeting reminder it has no auto-dismiss: the point is that it is still there when
/// the user comes back to the Mac, without having heard any sound. It goes away when the user
/// closes it, answers or hides every row, or answers the invitations somewhere else.
///
/// Same single-panel design as `CustomMeetingReminderController`: new alerts are merged into the
/// panel on screen and its root view is replaced in place. There is no queue.
@MainActor
final class MeetingInvitationAlertController: MeetingInvitationAlertPresenting {
    static let visibleRowLimit = 4

    /// Answers the row's meetings (a folded series as one series answer); the flag says whether
    /// the organizer is told. Returns whether it went as one series answer: a row folds meetings
    /// by subject and organizer, and unrelated ones are answered one by one. Throws when the
    /// server did not accept it.
    var onRespond: (([String], MeetingResponseAction, Bool) async throws -> Bool)?
    /// Where each new row's bell starts: the "Tell the organizer" setting.
    var notifyOrganizerByDefault: () -> Bool = { true }
    /// How long the outcome stays on a row before it leaves the panel.
    var resultLifetime: Duration = .seconds(2)
    /// Shows the given event in the popover.
    var onOpen: ((String) -> Void)?
    /// The user hid a row: its invitations leave the badge. Closing the whole panel does not call
    /// this — the badge is what remembers the invitations once the panel is gone.
    var onHide: (([String]) -> Void)?
    /// What else is on at the time of the given meetings (`CalendarService.conflictSummary`).
    var conflictSummary: (([String]) -> MeetingConflictSummary?)?
    /// Whether a cancelled row's meetings can be deleted (`CalendarService.canDeleteCancelled`).
    var canDeleteCancelled: (([String]) -> Bool)?
    /// Deletes a cancelled row's meetings, silently (`CalendarService.deleteCancelled`).
    var onDeleteCancelled: (([String]) async -> CancelledDeletionResult)?

    private var panel: NSPanel?
    private var hostingView: InvitationFirstMouseHostingView<MeetingInvitationBannerView>?
    private(set) var rows: [MeetingInvitationRow] = []
    private var localization: MeetingInvitationLocalization = .english
    /// The same clock as `CalendarService`, so "today" on the panel matches the rest of the app.
    private let clock: () -> Date
    private let log = Logger(subsystem: "com.owawidget", category: "InvitationAlert")

    init(clock: @escaping () -> Date = { Date() }) {
        self.clock = clock
    }

    func present(
        _ alerts: [MeetingInvitationAlert],
        events: [CalendarEvent],
        localization: MeetingInvitationLocalization,
        sound: MeetingReminderSound
    ) {
        self.localization = localization
        let byID = Self.index(events)
        var added = 0
        for alert in alerts {
            // A later change to the same meeting replaces the row about it: "moved" supersedes
            // "invited", "cancelled" supersedes both.
            let ids = Set(alert.eventIDs)
            rows.removeAll { !ids.isDisjoint(with: $0.alert.eventIDs) }
            rows.append(MeetingInvitationRow(
                alert: alert,
                canRespond: Self.canRespond(alert, byID: byID),
                sendingAction: nil,
                errorMessage: nil,
                notifyOrganizer: notifyOrganizerByDefault()
            ))
            added += 1
        }
        guard added > 0 else { return }
        // Invitations stay on top even when a cancellation arrives later: they are the rows that
        // need an answer. The sort is stable, so arrival order holds within each kind.
        rows = rows.enumerated().sorted {
            ($0.element.alert.change.displayRank, $0.offset) < ($1.element.alert.change.displayRank, $1.offset)
        }.map(\.element)
        log.info("present added=\(added, privacy: .public) rows=\(self.rows.count, privacy: .public)")
        DiagnosticLog.event("Invitation panel present added=\(added) rows=\(rows.count)")

        if panel == nil {
            showPanel()
        } else {
            refreshPanel()
        }
        sound.play()
    }

    func reconcile(with events: [CalendarEvent]) {
        guard !rows.isEmpty else { return }
        let byID = Self.index(events)
        let now = clock()
        rows = rows.compactMap { row in
            // Leave a row alone while its answer is in flight: the optimistic update has already
            // flipped the event, and dropping the row here would swallow a failure message.
            // Likewise for a row showing how its answer went: it leaves on its own timer.
            guard row.sendingAction == nil, row.result == nil, !row.isDeleting else { return row }
            let alive = row.alert.eventIDs.contains { byID[$0] != nil }
            guard alive else { return nil }
            if row.alert.change == .invited {
                let stillPending = row.alert.eventIDs.contains { id in
                    byID[id].map { MeetingInvitationPolicy.isAwaitingResponse($0, now: now) } ?? false
                }
                guard stillPending else { return nil }
            }
            var updated = row
            updated.canRespond = Self.canRespond(row.alert, byID: byID)
            return updated
        }
        if rows.isEmpty {
            closePanel()
        } else if panel != nil {
            refreshPanel()
        }
    }

    /// Account removal takes priority over in-flight RSVP, deletion and result timers.
    func discardAlerts(for accountID: UUID) {
        rows.removeAll { $0.alert.accountID == accountID }
        if rows.isEmpty { closePanel() } else { refreshPanel() }
    }

    func dismissAll() {
        rows = []
        closePanel()
    }

    // MARK: - Actions

    func respond(_ row: MeetingInvitationRow, action: MeetingResponseAction) {
        #if DEBUG
        let tappedIndex = rows.firstIndex(where: { $0.id == row.id })
        DiagnosticLog.event(
            "Invitation panel respond tap action=\(action) row=\(tappedIndex.map(String.init) ?? "missing") rows=\(rows.count) "
                + "sending=\(tappedIndex.flatMap { rows[$0].sendingAction }.map { "\($0)" } ?? "none") handler=\(onRespond != nil)"
        )
        #endif
        guard let index = rows.firstIndex(where: { $0.id == row.id }),
              rows[index].sendingAction == nil,
              rows[index].result == nil,
              let onRespond
        else { return }
        rows[index].sendingAction = action
        rows[index].errorMessage = nil
        refreshPanel()

        let rowID = row.id
        let eventIDs = row.alert.eventIDs
        let notify = rows[index].notifyOrganizer
        Task { @MainActor in
            do {
                let answeredSeries = try await onRespond(eventIDs, action, notify)
                #if DEBUG
                DiagnosticLog.event("Invitation panel respond done action=\(action)")
                #endif
                if let i = rows.firstIndex(where: { $0.id == rowID }) {
                    rows[i].sendingAction = nil
                    rows[i].result = MeetingInvitationRow.Result(
                        text: localization.summary(action: action, series: answeredSeries, notify: notify),
                        isSilent: !notify
                    )
                }
                scheduleRemoval(of: rowID)
            } catch {
                log.error("respond failed: \(error.localizedDescription, privacy: .private)")
                #if DEBUG
                DiagnosticLog.event("Invitation panel respond failed action=\(action) error=\((error as NSError).domain)#\((error as NSError).code)")
                #endif
                if let i = rows.firstIndex(where: { $0.id == rowID }) {
                    rows[i].sendingAction = nil
                    rows[i].errorMessage = localization.sendFailed
                }
            }
            if rows.isEmpty {
                closePanel()
            } else {
                refreshPanel()
            }
        }
    }

    private func delete(_ row: MeetingInvitationRow) {
        guard let index = rows.firstIndex(where: { $0.id == row.id }),
              !rows[index].isDeleting, rows[index].result == nil, !rows[index].deleteBlocked,
              let onDeleteCancelled
        else { return }
        rows[index].isDeleting = true
        rows[index].errorMessage = nil
        refreshPanel()
        let rowID = row.id
        let eventIDs = row.alert.eventIDs
        Task { @MainActor in
            let outcome = await onDeleteCancelled(eventIDs)
            if let i = rows.firstIndex(where: { $0.id == rowID }) {
                rows[i].isDeleting = false
                if outcome.deleted > 0 && outcome.failure == nil {
                    rows[i].result = MeetingInvitationRow.Result(text: localization.deletedText, isSilent: false)
                    scheduleRemoval(of: rowID)
                } else if let failure = outcome.failure {
                    var text = String(format: localization.deleteFailedFormat, failure.message)
                    if outcome.deleted > 0 {
                        text = String(format: localization.deletedPartFormat, outcome.deleted, outcome.requested) + ". " + text
                    }
                    rows[i].errorMessage = text
                    rows[i].deleteBlocked = failure.stopsRetries
                } else {
                    // Nothing left to delete: the meeting went somewhere else meanwhile.
                    rows.remove(at: i)
                }
            }
            if rows.isEmpty {
                closePanel()
            } else {
                refreshPanel()
            }
        }
    }

    private func scheduleRemoval(of rowID: UUID) {
        let lifetime = resultLifetime
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: lifetime)
            guard let self else { return }
            self.rows.removeAll { $0.id == rowID }
            if self.rows.isEmpty {
                self.closePanel()
            } else {
                self.refreshPanel()
            }
        }
    }

    private func toggleNotify(_ row: MeetingInvitationRow) {
        guard let index = rows.firstIndex(where: { $0.id == row.id }), rows[index].sendingAction == nil else { return }
        rows[index].notifyOrganizer.toggle()
        refreshPanel()
    }

    private func open(_ row: MeetingInvitationRow) {
        #if DEBUG
        DiagnosticLog.event("Invitation panel open tap handler=\(onOpen != nil)")
        #endif
        onOpen?(row.alert.representativeEventID)
    }

    private func hide(_ row: MeetingInvitationRow) {
        #if DEBUG
        DiagnosticLog.event("Invitation panel hide tap handler=\(onHide != nil)")
        #endif
        rows.removeAll { $0.id == row.id }
        onHide?(row.alert.eventIDs)
        if rows.isEmpty {
            closePanel()
        } else {
            refreshPanel()
        }
    }

    // MARK: - Panel

    private func makeView() -> MeetingInvitationBannerView {
        let visible = rows.prefix(Self.visibleRowLimit).map { row in
            var row = row
            // A cancelled meeting takes no time; a moved one is checked at its new time, which is
            // what the calendar holds now.
            row.conflict = row.alert.change == .cancelled ? nil : conflictSummary?(row.alert.eventIDs)
            row.canDelete = row.alert.change == .cancelled && (row.isDeleting || canDeleteCancelled?(row.alert.eventIDs) == true)
            return row
        }
        return MeetingInvitationBannerView(
            title: localization.title(for: rows.map(\.alert)),
            rows: visible,
            hiddenRowCount: rows.count - visible.count,
            localization: localization,
            now: clock(),
            onRespond: { [weak self] row, action in self?.respond(row, action: action) },
            onToggleNotify: { [weak self] row in self?.toggleNotify(row) },
            onOpen: { [weak self] row in self?.open(row) },
            onHide: { [weak self] row in self?.hide(row) },
            onDelete: { [weak self] row in self?.delete(row) },
            onClose: { [weak self] in
                #if DEBUG
                DiagnosticLog.event("Invitation panel close tap")
                #endif
                self?.dismissAll()
            }
        )
    }

    private func showPanel() {
        let panel = MovableAlertPanel(
            contentRect: NSRect(x: 0, y: 0, width: 360, height: 160),
            styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false

        let hosting = InvitationFirstMouseHostingView(rootView: makeView())
        hosting.translatesAutoresizingMaskIntoConstraints = false
        let container = NSView(frame: .zero)
        container.addSubview(hosting)
        NSLayoutConstraint.activate([
            hosting.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            hosting.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            hosting.topAnchor.constraint(equalTo: container.topAnchor),
            hosting.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
        panel.contentView = container
        self.panel = panel
        self.hostingView = hosting

        // Sized and positioned before it is ordered in — see `CustomMeetingReminderController`
        // for why an off-screen start ends up on the wrong monitor.
        let size = fittingSize(of: hosting, in: container)
        panel.setContentSize(size)
        position(panel, size: size)

        panel.alphaValue = 0
        // Background menu-bar app: `orderFrontRegardless` is what gets the panel on screen, and
        // `makeKey` lets the first click land on a button instead of activating the window.
        panel.orderFrontRegardless()
        panel.makeKey()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.18
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 1
        }
    }

    private func refreshPanel() {
        guard let panel, let hostingView, let container = panel.contentView else { return }
        hostingView.rootView = makeView()
        let size = fittingSize(of: hostingView, in: container)
        panel.setContentSize(size)
        position(panel, size: size)
    }

    private func closePanel() {
        panel?.close()
        panel = nil
        hostingView = nil
    }

    private func fittingSize(of hosting: NSView, in container: NSView) -> NSSize {
        container.layoutSubtreeIfNeeded()
        let fit = hosting.fittingSize
        return NSSize(width: max(360, fit.width), height: max(80, fit.height))
    }

    /// Same corner as the meeting reminder, stacked next to it when that one is on screen: two
    /// panels on top of each other would hide the older one completely.
    private func position(_ panel: NSPanel, size: NSSize) {
        if (panel as? MovableAlertPanel)?.restoreDraggedPosition() == true { return }
        guard let screen = NotificationScreenPolicy.current.resolve() else { return }
        let placement = NotificationPosition.current
        let margin: CGFloat = 16
        let origin = placement.origin(in: screen.visibleFrame, contentSize: size, margin: margin)

        let neighbours = NSApp.windows.filter {
            $0 !== panel && $0 is NSPanel && $0.isVisible && $0.level == .floating
        }
        panel.setFrameOrigin(AlertPlacement.stackedOrigin(
            preferred: origin, size: size, screen: screen.visibleFrame,
            neighbours: neighbours.map(\.frame), fromTop: placement.isTop
        ))
    }

    // MARK: - Helpers

    private static func index(_ events: [CalendarEvent]) -> [String: CalendarEvent] {
        Dictionary(events.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    /// A folded series is answered as a whole now (`CalendarService.reply(toInvitation:)`), so a
    /// row can be answered while any of its meetings still awaits an answer.
    static func canRespond(_ alert: MeetingInvitationAlert, byID: [String: CalendarEvent], now: Date = Date()) -> Bool {
        guard alert.change != .cancelled else { return false }
        return alert.eventIDs.contains { id in
            byID[id].map { MeetingInvitationPolicy.isAwaitingResponse($0, now: now) } ?? false
        }
    }
}

private final class InvitationFirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
