import SwiftUI
import AppKit

struct MeetingRowView: View {
    let event: CalendarEvent
    var compact: Bool = false
    /// When true, the Join action is rendered as a compact icon button (matching the
    /// timeline) instead of a full-width text button — leaves more room for long titles.
    var iconOnlyJoin: Bool = false
    /// When true, the row is dimmed to signal the meeting has already ended (used in
    /// search results, which span past days). Disabled by default so callers like the
    /// "next meeting" banner are unaffected.
    var isPast: Bool = false
    @EnvironmentObject private var calendarService: CalendarService
    @EnvironmentObject private var localization: LocalizationService
    @State private var didCopy = false
    @State private var isHovering = false

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            // Time column
            VStack(alignment: .trailing, spacing: 1) {
                Text(localization.shortTime(event.startDate))
                    .font(.app(compact ? .caption : .footnote, weight: .medium))
                    .foregroundStyle(timeColor)
                if !compact {
                    Text(localization.shortTime(event.endDate))
                        .font(.app(.micro))
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: compact ? 40 : 50, alignment: .trailing)

            // Status bar
            RoundedRectangle(cornerRadius: 1.5)
                .fill(statusColor)
                .frame(width: 3, height: compact ? 20 : 32)

            // Title + organizer
            VStack(alignment: .leading, spacing: 2) {
                Text(event.title)
                    .font(.app(compact ? .body : .headline, weight: .medium))
                    .lineLimit(1)
                    .foregroundStyle(event.isEffectivelyCancelled ? .secondary : .primary)
                    .strikethrough(event.isEffectivelyCancelled)

                if !compact, let organizer = event.organizer {
                    Text(organizer)
                        .font(.app(.caption))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 4)

            // Platform icon + Join button
            HStack(spacing: 6) {
                if event.isHappeningNow && !compact {
                    Text(localization.tr("meeting.now"))
                        .font(.app(.micro, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(Color.orange)
                        .clipShape(Capsule())
                }

                if event.responseType == .notResponded {
                    Image(systemName: "questionmark.circle")
                        .font(.app(compact ? .footnote : .body))
                        .foregroundStyle(.secondary)
                        .help(localization.tr("meeting.rsvp.pending.help"))
                        .accessibilityLabel(localization.tr("a11y.meeting.rsvp.pending"))
                }

                if event.showsAttachments {
                    Image(systemName: "paperclip")
                        .font(.app(compact ? .footnote : .body))
                        .foregroundStyle(.secondary)
                        .help(localization.tr("a11y.meeting.has.attachments"))
                }

                if event.platform != .generic {
                    Image(systemName: event.platform.systemIcon)
                        .foregroundStyle(meetingAccentColor(for: event))
                        .font(.app(compact ? .body : .title))
                        .help(event.platform.displayName(localization: localization))
                        .accessibilityLabel(event.platform.displayName(localization: localization))
                }

                if let url = event.joinURLForActions {
                    Button {
                        MeetingClipboard.copy(url.absoluteString)
                        didCopy = true
                        Task { try? await Task.sleep(for: .seconds(1.5)); didCopy = false }
                    } label: {
                        Image(systemName: didCopy ? "checkmark" : "doc.on.doc")
                            .copyFeedbackTransition(value: didCopy)
                            .font(.app(compact ? .footnote : .body))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help(localization.tr("meeting.copy.link"))
                    .accessibilityLabel(localization.tr("meeting.copy.link"))
                    .accessibilityHint(localization.tr("a11y.meeting.copy.link.hint"))

                    Button {
                        calendarService.openJoinURL(for: event)
                        PostJoinDismissController.shared.dismissAfterJoin(context: .popoverContent)
                    } label: {
                        if iconOnlyJoin {
                            Image(systemName: "arrow.right.circle.fill")
                                .font(.app(compact ? .headline : .largeTitle))
                                .foregroundStyle(meetingAccentColor(for: event))
                        } else {
                            Text(localization.tr("meeting.join"))
                                .font(.app(.footnote, weight: .semibold))
                                .lineLimit(1)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(meetingAccentColor(for: event).opacity(0.15))
                                .foregroundStyle(meetingAccentColor(for: event))
                                .clipShape(RoundedRectangle(cornerRadius: 5))
                        }
                    }
                    .buttonStyle(.plain)
                    .help(localization.tr("meeting.join.help", event.platform.displayName(localization: localization)))
                    .accessibilityLabel(localization.tr("a11y.meeting.join", event.title))
                    .accessibilityHint(localization.tr("meeting.join.help", event.platform.displayName(localization: localization)))
                }
            }
            .layoutPriority(1)
        }
        .padding(.vertical, compact ? 5 : 8)
        .padding(.horizontal, 14)
        .background(rowBackground)
        .opacity(isPast ? 0.5 : 1)
        .contentShape(Rectangle())
        .overlay(alignment: .trailing) {
            if isHovering, event.joinURLForActions == nil, calendarService.canDeleteCancelled(event) {
                CancelledTrashButton(event: event, compact: compact)
                    .padding(.trailing, 14)
            }
        }
        .onHover { isHovering = $0 }
        .meetingCopyContextMenu(event, localization: localization, service: calendarService)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(a11yEventSummary)
    }

    private var a11yEventSummary: String {
        let time: String
        if compact {
            time = localization.shortTime(event.startDate)
        } else {
            time = "\(localization.shortTime(event.startDate))–\(localization.shortTime(event.endDate))"
        }

        var parts: [String] = [event.title, time]
        if event.isHappeningNow {
            parts.append(localization.tr("meeting.happening.now"))
        }
        if !compact, let organizer = event.organizer, !organizer.isEmpty {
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
        if isPast {
            parts.append(localization.tr("a11y.meeting.past"))
        }
        return parts.joined(separator: ", ")
    }

    /// Trailing inset for the "now" badge so it clears the join cluster.
    private var rowBackground: Color {
        if event.isEffectivelyCancelled {
            return Color.secondary.opacity(0.06)
        }
        return event.isHappeningNow ? Color.orange.opacity(0.06) : Color.clear
    }

    private var timeColor: Color {
        .secondary
    }

    private var statusColor: Color {
        if event.isEffectivelyCancelled {
            return Color.secondary.opacity(0.45)
        }
        return meetingAccentColor(for: event).opacity(0.7)
    }
}
