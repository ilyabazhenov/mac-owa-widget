import SwiftUI
import AppKit

struct TimelineMeetingBlockView: View {
    let event: CalendarEvent
    var compact: Bool = false
    /// When `nil`, organizer is shown iff `!compact` (legacy). When set, overrides that rule.
    var showsOrganizer: Bool?
    var isSelected: Bool = false

    @EnvironmentObject private var localization: LocalizationService
    @EnvironmentObject private var calendarService: CalendarService
    @State private var didCopy = false
    /// The copy button shows on hover (and on the selected card) only: a column of identical
    /// copy icons down the timeline was noise next to the titles. Join stays visible — whether a
    /// meeting has a call to join is worth seeing at a glance.
    @State private var isHovering = false

    init(event: CalendarEvent, compact: Bool = false, showsOrganizer: Bool? = nil, isSelected: Bool = false) {
        self.event = event
        self.compact = compact
        self.showsOrganizer = showsOrganizer
        self.isSelected = isSelected
    }

    var body: some View {
        VStack(alignment: .leading, spacing: titleToMetaSpacing) {
            HStack(alignment: .top, spacing: 5) {
                Text(event.title)
                    .font(.app(compact ? .footnote : .body, weight: .semibold))
                    .foregroundStyle(event.isEffectivelyCancelled ? .secondary : .primary)
                    .strikethrough(event.isEffectivelyCancelled)
                    .lineLimit(compact ? 1 : 1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                // No height of its own: the button may reach below the title, but must not push
                // the line under it down.
                actionButtons.frame(height: 0, alignment: .top)
            }
            // Under the button, not beside it: a narrow column needs its whole width for the time.
            metaLine
                .padding(.trailing, compact || event.joinURLForActions == nil ? 0 : 30)
        }
        .padding(.leading, contentLeadingPadding)
        .padding(.top, contentTopPadding)
        .padding(.trailing, compact ? 4 : 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(backgroundColor)
        .overlay(alignment: .leading) {
            Rectangle()
                .fill(accentColor)
                .frame(width: accentWidth)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 6)
                .strokeBorder(borderColor, lineWidth: borderWidth)
        }
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .opacity((calendarService.dimPastMeetingsOnTimeline && event.isPast) ? 0.58 : 1.0)
        .onHover { isHovering = $0 }
        // A popover closed under the pointer sends no hover exit: start every opening unhovered.
        .onReceive(NotificationCenter.default.publisher(for: .owaPopoverDidOpen)) { _ in isHovering = false }
        .onDisappear { isHovering = false }
        .meetingCopyContextMenu(event, localization: localization, service: calendarService)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(a11yEventSummary)
    }

    @ViewBuilder
    private var actionButtons: some View {
        if let url = event.joinURLForActions {
            HStack(alignment: .top, spacing: 4) {
                if !compact {
                    Button {
                        MeetingClipboard.copy(url.absoluteString)
                        didCopy = true
                        Task { try? await Task.sleep(for: .seconds(1.5)); didCopy = false }
                    } label: {
                        Image(systemName: didCopy ? "checkmark" : "doc.on.doc")
                            .copyFeedbackTransition(value: didCopy)
                            .font(.app(.footnote))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 3)
                    // Faded rather than removed, so the title keeps its width and does not
                    // reflow under the pointer.
                    .opacity(showsCopyButton ? 1 : 0)
                    .allowsHitTesting(showsCopyButton)
                    .animation(.easeOut(duration: 0.12), value: showsCopyButton)
                    .help(localization.tr("meeting.copy.link"))
                    .accessibilityLabel(localization.tr("meeting.copy.link"))
                    .accessibilityHint(localization.tr("a11y.meeting.copy.link.hint"))
                }

                Button {
                    calendarService.openJoinURL(for: event)
                    PostJoinDismissController.shared.dismissAfterJoin(context: .popoverContent)
                } label: {
                    Image(systemName: "arrow.right.circle.fill")
                        .font(.app(compact ? .headline : .title))
                        .foregroundStyle(accentColor)
                }
                .buttonStyle(.plain)
                .padding(.top, compact ? 1 : 2)
                .help(localization.tr("meeting.join.help", event.platform.displayName(localization: localization)))
                .accessibilityLabel(localization.tr("a11y.meeting.join", event.title))
                .accessibilityHint(localization.tr("meeting.join.help", event.platform.displayName(localization: localization)))
            }
        } else if (isHovering || isSelected), calendarService.canDeleteCancelled(event) {
            // A cancelled meeting has no call to join: the trash takes that place, on hover only.
            CancelledTrashButton(event: event, compact: compact)
                .padding(.top, compact ? 1 : 3)
        }
    }

    /// Time, marks and organizer in one line. Parallel meetings leave a column too narrow for all
    /// of it, so whole parts go, the least telling first: the name, the role, the marks. The time
    /// stays, start and end, if in smaller type: it tells parallel meetings apart.
    private var metaLine: some View {
        ViewThatFits(in: .horizontal) {
            if shouldShowOrganizer, let organizer = event.organizer, !organizer.isEmpty {
                metaItems(showsRole: true, organizer: organizer)
            }
            metaItems(showsRole: true)
            metaItems(showsRole: false)
            timeText.lineLimit(1).minimumScaleFactor(0.7)
        }
    }

    private func metaItems(showsRole: Bool, organizer: String? = nil) -> some View {
        HStack(spacing: metaItemsSpacing) {
            timeText.fixedSize()

            if event.showsAttachments {
                Image(systemName: "paperclip")
                    .font(.app(.micro))
                    .foregroundStyle(.secondary)
                    .help(localization.tr("a11y.meeting.has.attachments"))
            }

            if event.responseType == .notResponded {
                Image(systemName: "questionmark.circle")
                    .font(.app(.micro))
                    .foregroundStyle(.secondary)
                    .help(localization.tr("meeting.rsvp.pending.help"))
                    .accessibilityLabel(localization.tr("a11y.meeting.rsvp.pending"))
            }

            if showsRole, event.isOrganizer {
                Text(localization.tr("meeting.role.organizer.short"))
                    .font(.app(.micro, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .fixedSize()
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1)
                    .background(Color.secondary.opacity(0.12))
                    .clipShape(RoundedRectangle(cornerRadius: 3))
                    .accessibilityLabel(localization.tr("meeting.role.organizer"))
            }

            if let organizer {
                Text("· \(organizer)")
                    .font(.app(.caption))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    // The name may be cut, but not down to a letter or two.
                    .frame(minWidth: 56, idealWidth: 56, maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var timeText: some View {
        Text("\(localization.shortTime(event.startDate))–\(localization.shortTime(event.endDate))")
            .font(.app(compact ? .micro : .caption, weight: .medium))
            .foregroundStyle(.secondary)
    }

    private var a11yEventSummary: String {
        let time = "\(localization.shortTime(event.startDate))–\(localization.shortTime(event.endDate))"
        var parts: [String] = [event.title, time]
        if event.isHappeningNow {
            parts.append(localization.tr("meeting.happening.now"))
        }
        if let organizer = event.organizer, !organizer.isEmpty {
            parts.append(organizer)
        }
        if event.joinURLForActions != nil {
            parts.append(localization.tr("a11y.meeting.has.join"))
        }
        if event.showsAttachments {
            parts.append(localization.tr("a11y.meeting.has.attachments"))
        }
        if event.isEffectivelyCancelled {
            parts.append(localization.tr("meeting.status.cancelled"))
        }
        return parts.joined(separator: ", ")
    }

    private var showsCopyButton: Bool {
        isHovering || isSelected || didCopy
    }

    private var shouldShowOrganizer: Bool {
        if let showsOrganizer {
            return showsOrganizer
        }
        return !compact
    }

    private var accentWidth: CGFloat { 3 }

    private var contentLeadingPadding: CGFloat {
        accentWidth + 5 + (compact ? 4 : 6)
    }

    var contentTopPadding: CGFloat {
        if isShortMeeting {
            return compact ? 0 : 1
        }
        return compact ? 2 : 3
    }

    private var isShortMeeting: Bool {
        event.duration <= 30 * 60
    }

    private var titleToMetaSpacing: CGFloat {
        isShortMeeting ? 1 : 2
    }

    private var metaItemsSpacing: CGFloat {
        isShortMeeting ? 2 : 4
    }

    private var accentColor: Color {
        if event.isEffectivelyCancelled {
            return Color.secondary.opacity(0.45)
        }
        return meetingAccentColor(for: event)
    }

    private var backgroundColor: Color {
        if event.isEffectivelyCancelled {
            return Color(nsColor: .controlBackgroundColor).opacity(0.55)
        }
        if isSelected {
            return meetingAccentColor(for: event).opacity(0.20)
        }
        return meetingAccentColor(for: event).opacity(0.13)
    }

    private var borderColor: Color {
        if event.isEffectivelyCancelled {
            return Color.secondary.opacity(0.22)
        }
        if isSelected {
            return accentColor
        }
        return meetingAccentColor(for: event).opacity(0.28)
    }

    var borderWidth: CGFloat {
        isSelected || event.isHappeningNow ? 1.5 : 1
    }
}
