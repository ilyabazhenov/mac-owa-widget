import AppKit
import SwiftUI

extension Notification.Name {
    static let owaFloatingCalendarDidOpen = Notification.Name("OWAWidget.floatingCalendarDidOpen")
}

@MainActor
final class FloatingCalendarPanel: ObservableObject {
    static let enabledKey = "floatingCalendarEnabled"
    private var window: NSPanel?

    func update(enabled: Bool, calendar: CalendarService, localization: LocalizationService) {
        guard enabled else {
            window?.orderOut(nil)
            return
        }
        if let window {
            guard !window.isVisible else { return }
            window.orderFrontRegardless()
            NotificationCenter.default.post(name: .owaFloatingCalendarDidOpen, object: window)
            return
        }
        guard let screen = NotificationScreenPolicy.current.resolve() else { return }
        let size = NSSize(width: 360, height: 348)
        let origin = NotificationPosition.bottomLeft.origin(in: screen.visibleFrame, contentSize: size, margin: 20)
        let panel = NSPanel(contentRect: NSRect(origin: origin, size: size),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.contentView = FirstMouseHostingView(rootView: FloatingCalendarView()
            .environmentObject(calendar)
            .environmentObject(localization)
            .presentationShield())
        panel.setFrameAutosaveName("OWAWidgetFloatingCalendar")
        window = panel
        panel.orderFrontRegardless()
        #if DEBUG
        DebugTextLog.append("Floating calendar opened", to: "desktop.log")
        #endif
    }
}

private struct FloatingCalendarView: View {
    @EnvironmentObject private var service: CalendarService
    @EnvironmentObject private var localization: LocalizationService
    @AppStorage(FloatingCalendarPanel.enabledKey) private var enabled = false
    @State private var offset = 0

    var body: some View {
        TimelineView(.everyMinute) { context in
            let day = FloatingCalendarDay(now: context.date, offset: offset, calendar: AppTimeZone.calendar)
            let date = localization.formatDate(day.interval.start, format: "EEE, d MMM")
            let section = MeetingDaySection.partition(events: service.events, label: date,
                                                      dayStart: day.interval.start, dayEnd: day.interval.end)
            let complete = service.calendarIsComplete && day.fullyCovered(by: service.eventCoverage?.interval)
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Text(date)
                        .font(.headline)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .overlay { PanelDragHandle() }
                    Button { offset -= 1 } label: { Image(systemName: "chevron.left") }
                        .disabled(!day.hasPrevious)
                        .accessibilityLabel(localization.tr("a11y.nav.previous.day"))
                    Button(localization.tr("popover.nav.today")) { offset = 0 }
                        .disabled(day.offset == 0)
                    Button { offset += 1 } label: { Image(systemName: "chevron.right") }
                        .disabled(!day.hasNext)
                        .accessibilityLabel(localization.tr("a11y.nav.next.day"))
                    Divider().frame(height: 16)
                    Button { enabled = false } label: { Image(systemName: "xmark") }
                        .accessibilityLabel(localization.tr("a11y.close"))
                }
                .buttonStyle(.plain)
                .padding(12)
                Divider()
                if !complete {
                    Text(localization.tr(service.syncStatus.isSyncing ? "popover.day.loading" : "desktop.incomplete"))
                        .font(.caption).foregroundStyle(.secondary).padding(.top, 4)
                }
                MeetingListView(
                    sections: [section],
                    onSelect: { event in
                        service.requestEventFocus(event.id)
                        MenuBarPopoverOpener.open()
                    },
                    showsDayLabel: false,
                    emptyMessage: complete ? localization.tr("popover.day.empty") : nil,
                    isSyncing: service.syncStatus.isSyncing,
                    followsPopover: false
                )
            }
            .frame(width: 360, height: 348)
            .background(Color(nsColor: .windowBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }
}
