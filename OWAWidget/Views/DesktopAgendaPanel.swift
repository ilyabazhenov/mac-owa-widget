import AppKit
import SwiftUI

/// A desktop-level panel works on macOS 13 and shares the app's in-memory state.
@MainActor
final class DesktopAgendaPanel: ObservableObject {
    static let enabledKey = "desktopAgendaEnabled"
    private var panel: NSPanel?
    private var displayedSections: DesktopSections?

    func update(enabled: Bool, sections: DesktopSections, calendar: CalendarService, mail: MailService, localization: LocalizationService) {
        guard enabled else {
            panel?.orderOut(nil)
            return
        }
        let size = NSSize(width: 320, height: sections.height)
        let view = DesktopAgendaView(calendar: calendar, mail: mail, localization: localization, sections: sections)
        if let panel {
            if displayedSections != sections {
                let top = CGPoint(x: panel.frame.minX, y: panel.frame.maxY)
                panel.contentView = FirstMouseHostingView(rootView: view)
                place(panel, size: size, top: top)
                displayedSections = sections
            }
            panel.orderFrontRegardless()
            return
        }
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let origin = NotificationPosition.topLeft.origin(in: screen.visibleFrame, contentSize: size, margin: 20)
        let window = NSPanel(contentRect: NSRect(origin: origin, size: size),
                             styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        window.hidesOnDeactivate = false
        window.isReleasedWhenClosed = false
        window.isMovableByWindowBackground = true
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.contentView = FirstMouseHostingView(rootView: view)
        window.setFrameAutosaveName("OWAWidgetDesktopAgenda")
        place(window, size: size, top: CGPoint(x: window.frame.minX, y: window.frame.maxY))
        displayedSections = sections
        panel = window
        window.orderFrontRegardless()
        #if DEBUG
        DebugTextLog.append("Desktop panel created", to: "desktop.log")
        #endif
    }

    private func place(_ panel: NSPanel, size: NSSize, top: CGPoint) {
        let origin = AlertPlacement.origin(topLeft: top, size: size, screens: NSScreen.screens.map(\.visibleFrame))
        panel.setFrame(NSRect(origin: origin, size: size), display: true)
        #if DEBUG
        DebugTextLog.append("Applied desktop section layout", to: "desktop.log")
        #endif
    }
}

private struct DesktopAgendaView: View {
    @ObservedObject var calendar: CalendarService
    @ObservedObject var mail: MailService
    @ObservedObject var localization: LocalizationService
    let sections: DesktopSections

    var body: some View {
        TimelineView(.everyMinute) { context in
            let now = context.date
            let agenda = DesktopAgenda(
                events: calendar.events, now: now, calendar: AppTimeZone.calendar,
                coverage: calendar.calendarIsComplete ? calendar.eventCoverage?.interval : nil,
                mailEnabled: mail.isAvailable, inboxUnread: mail.inboxUnreadCount, sections: sections
            )
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Button(action: { MenuBarPopoverOpener.open() }) {
                        Label(localization.formatDate(now, format: "EEE, d MMM"), systemImage: "calendar")
                            .font(.headline)
                    }
                    PanelDragHandle().frame(height: 22)
                    Text(AppTimeZone.shortLabel).font(.caption).foregroundStyle(.secondary)
                }
                if let state = agenda.status {
                    Text(status(state, now: now))
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(state == .unknown ? Color.orange : Color.primary)
                        .lineLimit(1).minimumScaleFactor(0.8)
                } else if sections.contains(.meetings) && agenda.meetings.isEmpty {
                    Text(localization.tr(agenda.coversToday ? "desktop.clear" : "desktop.incomplete"))
                        .foregroundStyle(.secondary)
                }
                ForEach(agenda.meetings) { event in
                    Button {
                        calendar.requestEventFocus(event.id)
                        MenuBarPopoverOpener.open()
                    } label: {
                        HStack(spacing: 8) {
                            VStack(alignment: .leading, spacing: 1) {
                                if !AppTimeZone.calendar.isDate(event.startDate, inSameDayAs: now) {
                                    Text(localization.daySectionLabel(for: event.startDate, relativeTo: now))
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                Text(localization.shortTime(event.startDate))
                                    .monospacedDigit().foregroundStyle(Color.accentColor)
                            }
                            .fixedSize(horizontal: true, vertical: false)
                            Text(event.title).lineLimit(1)
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.secondary)
                        }
                        .contentShape(Rectangle())
                    }
                }
                Spacer(minLength: 0)
                if let count = agenda.unread {
                    Button {
                        NotificationCenter.default.post(name: .openMailShortcut, object: nil)
                    } label: {
                        Label(localization.tr("menubar.mail.unread", count), systemImage: "envelope")
                            .font(.callout)
                    }
                } else if sections == .mail {
                    Label(localization.tr("desktop.mail.unavailable"), systemImage: "envelope")
                        .foregroundStyle(.secondary)
                }
            }
            .buttonStyle(.plain)
            .padding(16)
            .frame(width: 320, height: sections.height, alignment: .topLeading)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
    }

    private func status(_ status: DesktopAgenda.Status, now: Date) -> String {
        switch status {
        case .unknown: return localization.tr("desktop.incomplete")
        case .clear: return localization.tr("desktop.clear")
        case .freeUntil(let start): return localization.tr("menubar.smart.tip.free.until", localization.shortTime(start))
        case .busyUntil(let end):
            let time = AppTimeZone.calendar.isDate(end, inSameDayAs: now)
                ? localization.shortTime(end) : localization.formatDate(end, format: "d MMM, HH:mm")
            return localization.tr("desktop.busy", time)
        }
    }
}
