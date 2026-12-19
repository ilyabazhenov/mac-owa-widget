import SwiftUI
import AppKit

struct MeetingDetailPanelView: View {
    let event: CalendarEvent
    let onClose: () -> Void

    @EnvironmentObject private var localization: LocalizationService
    @AccessibilityFocusState private var closeButtonFocused: Bool
    @State private var contentHeight: CGFloat = 0
    @State private var isHoveringTitle = false
    @State private var didCopyTitle = false

    private let headerHeight: CGFloat = 48
    private let dividerHeight: CGFloat = 1
    /// Only keeps the card from collapsing while attendees are still loading — the height itself
    /// comes from the content.
    private let minPanelHeight: CGFloat = 150
    private let maxPanelHeight: CGFloat = 400

    var body: some View {
        VStack(spacing: 0) {
            panelHeader

            Divider()

            // Indicators stay on: a full agenda can be several screens long, and without the
            // scrollbar users read the clipped text as "the description is truncated".
            ScrollView(.vertical) {
                MeetingDetailContentView(event: event) {
                    onClose()
                }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .background(
                        GeometryReader { proxy in
                            Color.clear.preference(key: DetailContentHeightKey.self, value: proxy.size.height)
                        }
                    )
            }
        }
        // The card hugs its content instead of always filling the maximum height: a short meeting
        // otherwise left a large blank area, and it left almost nothing beside the card to click
        // in order to dismiss it.
        .frame(maxWidth: .infinity, minHeight: panelHeight, maxHeight: panelHeight)
        .onPreferenceChange(DetailContentHeightKey.self) { contentHeight = $0 }
        .background(
            RoundedRectangle(cornerRadius: 14)
                .fill(Color(nsColor: .windowBackgroundColor))
                .shadow(color: .black.opacity(0.16), radius: 14, y: 6)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 14)
                .stroke(Color(nsColor: .separatorColor).opacity(0.35), lineWidth: 1)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(localization.tr("a11y.meeting.details"))
        .onAppear { closeButtonFocused = true }
    }

    /// The divider between header and content counts too: a card one point short of its content
    /// keeps a scroll bar (and clips the bottom padding) even though everything would fit.
    private var panelHeight: CGFloat {
        min(max(contentHeight + headerHeight + dividerHeight, minPanelHeight), maxPanelHeight)
    }

    private var panelHeader: some View {
        HStack(spacing: 10) {
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.app(.footnote, weight: .semibold))
                    .foregroundStyle(Color(nsColor: .labelColor))
                    .frame(width: 28, height: 28)
                    .background(
                        Circle()
                            .fill(Color(nsColor: .controlBackgroundColor))
                    )
            }
            .buttonStyle(.plain)
            .accessibilityLabel(localization.tr("a11y.close"))
            .accessibilityHint(localization.tr("a11y.meeting.details.close.hint"))
            .accessibilityFocused($closeButtonFocused)

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Text(event.title)
                        .font(.app(.headline, weight: .semibold))
                        .foregroundStyle(Color(nsColor: event.isEffectivelyCancelled ? .secondaryLabelColor : .labelColor))
                        .strikethrough(event.isEffectivelyCancelled)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        // The header has room for one line only; the tooltip is where a long title is readable.
                        .help(event.title)

                    copyTitleButton
                }

                Text("\(localization.shortTime(event.startDate))–\(localization.shortTime(event.endDate))")
                    .font(.app(.footnote, weight: .medium))
                    .foregroundStyle(Color(nsColor: .secondaryLabelColor))
                    .lineLimit(1)
            }
            .contentShape(Rectangle())
            .onHover { isHoveringTitle = $0 }
            .meetingCopyContextMenu(event, localization: localization)

            Spacer(minLength: 8)

            if event.platform != .generic {
                Image(systemName: event.platform.systemIcon)
                    .font(.app(.headline))
                    .foregroundStyle(event.isHappeningNow ? .orange : meetingAccentColor(for: event))
                    .accessibilityLabel(event.platform.displayName(localization: localization))
            }
        }
        .padding(.horizontal, 12)
        .frame(height: headerHeight)
    }

    /// Hidden until the title is hovered, but always laid out (opacity, not `if`): toggling its
    /// presence would re-truncate the title under the cursor, and keyboard / VoiceOver users reach
    /// it without hovering at all.
    private var copyTitleButton: some View {
        Button {
            MeetingClipboard.copyTitle(of: event)
            didCopyTitle = true
            Task { try? await Task.sleep(for: .seconds(1.5)); didCopyTitle = false }
        } label: {
            Image(systemName: didCopyTitle ? "checkmark" : "doc.on.doc")
                .copyFeedbackTransition(value: didCopyTitle)
                .font(.app(.caption))
                .foregroundStyle(.secondary)
                .frame(width: 16, height: 16)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(isHoveringTitle || didCopyTitle ? 1 : 0)
        .help(localization.tr("meeting.copy.title"))
        .accessibilityLabel(localization.tr("meeting.copy.title"))
        .accessibilityHint(localization.tr("a11y.meeting.copy.title.hint"))
    }
}

/// Height of the scrollable content, used to size the card to what it actually shows.
private struct DetailContentHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

struct MeetingDetailContentView: View {
    let event: CalendarEvent
    var onJoinCompleted: () -> Void = {}

    @EnvironmentObject private var localization: LocalizationService
    @EnvironmentObject private var calendarService: CalendarService

    /// Attendees and the full agenda arrive in one `GetCalendarEvent` response, so the load lives
    /// here (above both consumers) instead of inside the attendee list.
    @State private var detailsState: DetailsLoadState = .idle
    /// Built once per body — never in `body`. Parsing an invite's markup and composing the
    /// attributed string costs a few milliseconds, and the panel re-renders on every sync tick;
    /// worse, handing the text view a freshly built string resets the user's selection.
    @State private var bodyAttributed: NSAttributedString?

    /// Grows when the user asks to load the details again.
    @State private var detailsAttempt = 0

    private struct DetailsRequest: Equatable {
        let eventID: String
        let attempt: Int
    }

    enum DetailsLoadState: Equatable {
        case idle, loading, loaded(CalendarEventDetails), failed
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            MeetingDetailActionsView(event: event, onJoinCompleted: onJoinCompleted)

            VStack(alignment: .leading, spacing: 8) {
                // Time lives in the header; this row carries only the date to avoid repeating it.
                detailRow(systemImage: "clock", text: dayLabel)

                if event.isEffectivelyCancelled {
                    detailRow(systemImage: "xmark.circle", text: localization.tr("meeting.status.cancelled"))
                }

                if event.isOrganizer {
                    detailRow(systemImage: "person.fill.checkmark", text: localization.tr("meeting.role.organizer"))
                }

                if let locationLabel {
                    detailRow(systemImage: "mappin.and.ellipse", text: locationLabel)
                }

                if let categoriesLine = categoriesLine {
                    detailRow(systemImage: "tag", text: categoriesLine)
                }

                // The organizer's own name is redundant when "You are the organizer" already shows above.
                if let organizer = event.organizer, !event.isOrganizer {
                    detailRow(systemImage: "person", text: organizer)
                }

                // Above the attendees: a long roster, once unfolded, would push the files away.
                MeetingAttachmentsView(event: event, state: detailsState) { detailsAttempt += 1 }

                MeetingAttendeesView(event: event, state: detailsState)

                if let mail = MailService.current, mail.isAvailable {
                    MeetingRelatedMailView(mail: mail, event: event, attendees: loadedAttendees)
                }
            }

            if let bodyAttributed, bodyAttributed.length > 0 {
                Divider()
                MeetingBodyView(attributed: bodyAttributed)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .task(id: DetailsRequest(eventID: event.id, attempt: detailsAttempt)) {
            // The truncated preview is rendered right away and replaced by the full agenda once it
            // arrives, so the panel never sits empty while the request is in flight.
            detailsState = .loading
            MeetingAttachmentsModel.shared.cardDidAppear(event, in: .popover)
            bodyAttributed = MeetingBodyRenderer.attributedBody(text: event.displayBody, html: nil)
            do {
                let details = try await calendarService.loadDetails(for: event)
                guard !Task.isCancelled else { return }
                detailsState = .loaded(details)
                // Tables are rebuilt from the original markup when it is available; without it
                // (cached text after a restart, or a plain-text body) the same text renders as
                // running text.
                let text = details.body ?? event.displayBody
                let html = details.bodyHTML
                // Parsed off the main actor: the markup is whatever the sender put in the
                // invitation, and a large body must not freeze the menu bar while it converts.
                let nodes = await Task.detached(priority: .userInitiated) {
                    MeetingBodyRenderer.nodes(text: text, html: html)
                }.value
                guard !Task.isCancelled else { return }
                bodyAttributed = nodes.flatMap(MeetingBodyRenderer.attributedBody(nodes:))
            } catch {
                // A cancelled task (panel dismissed or switched meetings) must not clobber the
                // state the replacement task is already setting.
                guard !Task.isCancelled else { return }
                detailsState = .failed
            }
        }
        .onDisappear { MeetingAttachmentsModel.shared.cardDidDisappear(event, in: .popover) }
    }

    private var loadedAttendees: [EventAttendee] {
        if case .loaded(let details) = detailsState { return details.attendees }
        return event.detailedAttendees ?? []
    }

    private func detailRow(systemImage: String, text: String) -> some View {
        Label {
            Text(text)
                .lineLimit(2)
        } icon: {
            Image(systemName: systemImage)
                .frame(width: 16)
        }
        .font(.app(.body))
        .foregroundStyle(.secondary)
    }

    private var dayLabel: String {
        let formatter = DateFormatter()
        formatter.timeZone = AppTimeZone.zone
        formatter.dateFormat = "EEEE, d MMMM"
        return formatter.string(from: event.startDate)
    }

    private var locationLabel: String? {
        let trimmed = event.location?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if trimmed.isEmpty {
            return localization.tr("meeting.location.unspecified")
        }
        // When the "location" is just the join link, the Join/Copy buttons already represent it.
        if let join = event.joinURL?.absoluteString,
           trimmed == join.trimmingCharacters(in: .whitespacesAndNewlines) {
            return nil
        }
        return trimmed
    }

    private var categoriesLine: String? {
        let cats = event.categories
        guard !cats.isEmpty else { return nil }
        let maxShow = 2
        let head = cats.prefix(maxShow).joined(separator: ", ")
        guard cats.count > maxShow else {
            return "\(localization.tr("meeting.categories")): \(head)"
        }
        let rest = cats.count - maxShow
        return "\(localization.tr("meeting.categories")): \(head) (\(localization.tr("meeting.categories.more", rest)))"
    }
}

/// Meeting body: real tables, clickable links and system-wide text selection.
///
/// Rendered by AppKit rather than SwiftUI: a `VStack` of `Text` rows could not be selected across
/// rows, and `Grid` split the width evenly between columns, squeezing an agenda's task column into
/// two words per line. The string arrives ready-made — see `MeetingDetailContentView`.
private struct MeetingBodyView: View {
    let attributed: NSAttributedString

    var body: some View {
        SelectableAttributedText(attributed: attributed) { url in
            // Links come from server-controlled calendar data: route them through the same
            // scheme allow-list as join links, and close the popover so the browser doesn't
            // come up behind a floating panel.
            guard MeetingURLOpener.open(url) else { return }
            PostJoinDismissController.shared.dismissAfterJoin(context: .detailPanel)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct MeetingAttendeesView: View {
    let event: CalendarEvent
    /// Owned by `MeetingDetailContentView`: attendees and the agenda share one request.
    let state: MeetingDetailContentView.DetailsLoadState

    @EnvironmentObject private var localization: LocalizationService

    /// `nil` = follow the automatic policy; set once the user clicks the header.
    @State private var expandOverride: Bool?

    var body: some View {
        Group {
            switch state {
            case .idle, .loading:
                statusRow {
                    HStack(spacing: 6) {
                        ProgressView()
                            .controlSize(.mini)
                        Text(localization.tr("meeting.attendees.loading"))
                    }
                }
            case .failed:
                statusRow { Text(localization.tr("meeting.attendees.failed")) }
            case .loaded(let details):
                attendeesList(details.attendees)
            }
        }
        // Switching meetings inside the same panel must not carry the previous choice over.
        .onChange(of: event.id) { _ in expandOverride = nil }
    }

    /// Two flexible columns so long Russian full names share the panel width; truncated names
    /// reveal in full on hover (`.help`).
    private let columns = [
        GridItem(.flexible(), spacing: 10, alignment: .leading),
        GridItem(.flexible(), spacing: 10, alignment: .leading),
    ]

    @ViewBuilder
    private func attendeesList(_ attendees: [EventAttendee]) -> some View {
        let visible = MeetingAttendeeList.forDisplay(attendees, organizer: event.organizer)
        if !visible.isEmpty {
            let required = visible.filter { $0.kind == .required }
            let optional = visible.filter { $0.kind == .optional }
            // Exchange exposes per-attendee response tracking only to the organizer; for everyone
            // else every status comes back "Unknown", so we drop the (meaningless) circles and explain.
            let showStatus = event.isOrganizer

            let isExpanded = expandOverride ?? MeetingAttendeeList.autoExpands(count: visible.count)

            VStack(alignment: .leading, spacing: 8) {
                header(count: visible.count, isExpanded: isExpanded)

                if isExpanded {
                    if !showStatus {
                        Label(localization.tr("meeting.attendees.status.organizerOnly"), systemImage: "info.circle")
                            .font(.app(.footnote))
                            .foregroundStyle(.tertiary)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.leading, 22)
                    }

                    group(titleKey: "meeting.attendees.required", attendees: required, showStatus: showStatus)
                    group(titleKey: "meeting.attendees.optional", attendees: optional, showStatus: showStatus)
                }
            }
        }
    }

    /// Clickable header: on a 200-person invite the roster otherwise buries the agenda, so a large
    /// list starts folded and the count alone stays visible.
    private func header(count: Int, isExpanded: Bool) -> some View {
        Button {
            expandOverride = !isExpanded
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: "person.2")
                    .frame(width: 16)
                Text(localization.tr("meeting.attendees.title"))
                Text("\(count)")
                    .foregroundStyle(.tertiary)
                Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                    .font(.app(.micro, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .font(.app(.body, weight: .medium))
            .foregroundStyle(.secondary)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(localization.tr(isExpanded ? "meeting.attendees.collapse" : "meeting.attendees.expand"))
        .accessibilityLabel(localization.tr(isExpanded ? "meeting.attendees.collapse" : "meeting.attendees.expand"))
        .accessibilityValue("\(count)")
    }

    @ViewBuilder
    private func group(titleKey: String, attendees: [EventAttendee], showStatus: Bool) -> some View {
        if !attendees.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text(localization.tr(titleKey))
                    .font(.app(.caption, weight: .semibold))
                    .foregroundStyle(.tertiary)
                LazyVGrid(columns: columns, alignment: .leading, spacing: 4) {
                    ForEach(attendees) { attendee in
                        attendeeRow(attendee, showStatus: showStatus)
                    }
                }
            }
            .padding(.leading, 22)
        }
    }

    @ViewBuilder
    private func attendeeRow(_ attendee: EventAttendee, showStatus: Bool) -> some View {
        HStack(spacing: 6) {
            if showStatus {
                statusIcon(for: attendee.response)
            } else {
                // Neutral bullet: no status available, so don't imply "no response".
                // A 3 pt dot is a shape, not type: outside the scale on purpose.
                Image(systemName: "circle.fill")
                    .font(.system(size: 3))
                    .foregroundStyle(.tertiary)
                    .frame(width: 14)
                    .accessibilityHidden(true)
            }
            Text(attendee.name)
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .font(.app(.body))
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .help(attendee.name)
    }

    private func statusIcon(for response: MeetingResponseType) -> some View {
        let style = responseStyle(response)
        return Image(systemName: style.icon)
            .foregroundStyle(style.color)
            .frame(width: 14)
            .accessibilityLabel(localization.tr(style.a11yKey))
    }

    @ViewBuilder
    private func statusRow<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: "person.2")
                .frame(width: 16)
            content()
        }
        .font(.app(.body))
        .foregroundStyle(.secondary)
    }

    private func responseStyle(_ response: MeetingResponseType) -> (icon: String, color: Color, a11yKey: String) {
        switch response {
        case .accepted:     return ("checkmark.circle.fill", .green, "meeting.attendees.status.accepted")
        case .tentative:    return ("questionmark.circle.fill", .orange, "meeting.attendees.status.tentative")
        case .declined:     return ("xmark.circle.fill", .red, "meeting.attendees.status.declined")
        case .organizer:    return ("person.fill.checkmark", .secondary, "meeting.attendees.status.organizer")
        case .notResponded: return ("circle", .secondary, "meeting.attendees.status.noresponse")
        }
    }
}

/// Pure presentation logic for the attendee list, factored out for testing: drops the organizer
/// (who is shown on their own row, and whom Exchange also lists among the required attendees) and
/// sorts the remainder alphabetically.
enum MeetingAttendeeList {
    /// Up to this many participants the list is worth showing straight away; beyond it the roster
    /// (company-wide invites run into the hundreds) would push the agenda out of the panel.
    static let autoExpandLimit = 8

    static func autoExpands(count: Int) -> Bool { count <= autoExpandLimit }

    static func forDisplay(_ attendees: [EventAttendee], organizer: String?) -> [EventAttendee] {
        let organizerKey = organizer?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return attendees
            .filter { attendee in
                if attendee.response == .organizer { return false }
                if let organizerKey, !organizerKey.isEmpty,
                   attendee.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == organizerKey {
                    return false
                }
                return true
            }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
}

private struct MeetingDetailActionsView: View {
    let event: CalendarEvent
    var onJoinCompleted: () -> Void = {}

    @EnvironmentObject private var localization: LocalizationService
    @EnvironmentObject private var calendarService: CalendarService
    @State private var didCopy = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let url = event.joinURLForActions {
                HStack(spacing: 10) {
                    Button {
                        calendarService.openJoinURL(for: event)
                        onJoinCompleted()
                        PostJoinDismissController.shared.dismissAfterJoin(context: .detailPanel)
                    } label: {
                        HStack(spacing: 5) {
                            // See NextMeetingBannerView: font/colour pinned per child rather
                            // than inherited from the HStack.
                            Image(systemName: "arrow.right.circle.fill")
                                .font(.app(.body))
                                .foregroundStyle(.white)
                            Text(localization.tr("meeting.join"))
                                .font(.app(.body, weight: .semibold))
                                .foregroundStyle(.white)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(event.isHappeningNow ? Color.orange : meetingAccentColor(for: event))
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(localization.tr("a11y.meeting.join", event.title))
                    .accessibilityHint(localization.tr("meeting.join.help", event.platform.displayName(localization: localization)))

                    Button {
                        MeetingClipboard.copy(url.absoluteString)
                        didCopy = true
                        Task { try? await Task.sleep(for: .seconds(1.5)); didCopy = false }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: didCopy ? "checkmark" : "doc.on.doc")
                                .copyFeedbackTransition(value: didCopy)
                            Text(localization.tr("meeting.copy.link"))
                        }
                        .font(.app(.body))
                        .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help(localization.tr("meeting.copy.link"))
                    .accessibilityLabel(localization.tr("meeting.copy.link"))
                    .accessibilityHint(localization.tr("a11y.meeting.copy.link.hint"))
                }
            }

            if calendarService.canDeleteCancelled(event) {
                DeleteCancelledMeetingView(event: event, onDeleted: onJoinCompleted)
            }

            if event.acceptsResponse {
                RSVPActionsView(event: event)
            }
        }
    }
}

private struct RSVPActionsView: View {
    let event: CalendarEvent
    @EnvironmentObject private var calendarService: CalendarService
    @EnvironmentObject private var localization: LocalizationService

    @State private var sendingAction: MeetingResponseAction? = nil
    @State private var feedbackState: FeedbackState = .none
    /// Scope, the organizer flag and the comment are set before pressing an answer button; they
    /// start from the series state and the "Tell the organizer" setting.
    @State private var didSetDefaults = false
    @State private var answersSeries = false
    @State private var notifyOrganizer = true
    @State private var isCommenting = false
    @State private var comment = ""
    @FocusState private var commentFocused: Bool

    private enum FeedbackState: Equatable {
        case none, success(String, silent: Bool), failure(String)
    }

    private struct RSVPOption {
        let action: MeetingResponseAction
        let responseType: MeetingResponseType
        let icon: String
        let labelKey: String
        let color: Color
    }

    private let options: [RSVPOption] = [
        RSVPOption(action: .accept, responseType: .accepted, icon: "checkmark", labelKey: "meeting.rsvp.accept", color: .green),
        RSVPOption(action: .tentative, responseType: .tentative, icon: "questionmark", labelKey: "meeting.rsvp.tentative", color: .orange),
        RSVPOption(action: .decline, responseType: .declined, icon: "xmark", labelKey: "meeting.rsvp.decline", color: .red),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if event.isRecurring {
                Picker("", selection: $answersSeries) {
                    Text(localization.tr("meeting.reply.scope.series")).tag(true)
                    Text(localization.tr("meeting.reply.scope.one")).tag(false)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .controlSize(.small)
                .fixedSize()
                .disabled(sendingAction != nil)
                .accessibilityLabel(localization.tr("meeting.reply.scope.label"))
            }

            if isCommenting && notifyOrganizer {
                commentEditor
            }

            HStack(spacing: 6) {
                ForEach(options, id: \.action) { option in
                    rsvpButton(for: option)
                }
            }

            HStack(spacing: 6) {
                Toggle(isOn: $notifyOrganizer) {
                    Text(localization.tr("meeting.reply.notify")).font(.app(.footnote))
                }
                .toggleStyle(.checkbox)
                .controlSize(.small)
                .disabled(sendingAction != nil)
                Spacer(minLength: 8)
                if notifyOrganizer {
                    Button {
                        if isCommenting {
                            isCommenting = false
                            comment = ""
                        } else {
                            isCommenting = true
                            commentFocused = true
                        }
                    } label: {
                        Label(
                            localization.tr(isCommenting ? "meeting.reply.comment.remove" : "meeting.reply.comment.add"),
                            systemImage: isCommenting ? "xmark" : "plus"
                        )
                        .font(.app(.footnote))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Color.accentColor)
                    .disabled(sendingAction != nil)
                }
            }

            if !notifyOrganizer {
                Text(localization.tr("meeting.reply.silent.hint"))
                    .font(.app(.footnote))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 20)
            }

            switch feedbackState {
            case .none:
                EmptyView()
            case .success(let text, let silent):
                Label(text, systemImage: silent ? "bell.slash" : "checkmark.circle.fill")
                    .font(.app(.footnote))
                    .foregroundStyle(.green)
                    .accessibilityLabel(text)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            case .failure(let message):
                Label(message, systemImage: "exclamationmark.circle.fill")
                    .font(.app(.footnote))
                    .foregroundStyle(.red)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel(message)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .animation(.easeInOut(duration: 0.2), value: feedbackState == .none)
        .onAppear {
            setDefaultsIfNeeded()
            takeCommentRequest()
        }
        .onChange(of: calendarService.replyCommentRequestEventID) { _ in takeCommentRequest() }
        .onChange(of: event.id) { _ in
            didSetDefaults = false
            isCommenting = false
            comment = ""
            feedbackState = .none
            setDefaultsIfNeeded()
        }
    }

    private var commentEditor: some View {
        VStack(alignment: .leading, spacing: 3) {
            ZStack(alignment: .topLeading) {
                if comment.isEmpty {
                    Text(localization.tr("meeting.reply.comment.placeholder"))
                        .font(.app(.body))
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .allowsHitTesting(false)
                }
                TextEditor(text: $comment)
                    .font(.app(.body))
                    .scrollContentBackground(.hidden)
                    .focused($commentFocused)
                    .frame(minHeight: 40, maxHeight: 84)
                    .fixedSize(horizontal: false, vertical: true)
                    .onChange(of: comment) { value in
                        if value.count > MeetingReplyOptions.commentLimit {
                            comment = String(value.prefix(MeetingReplyOptions.commentLimit))
                        }
                    }
                    .accessibilityLabel(localization.tr("meeting.reply.comment.placeholder"))
            }
            .padding(.horizontal, 3)
            .padding(.vertical, 5)
            .background(Color(nsColor: .textBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay {
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(commentFocused ? Color.accentColor.opacity(0.6) : Color(nsColor: .separatorColor), lineWidth: commentFocused ? 2 : 1)
            }
            HStack {
                Text(localization.tr("meeting.reply.comment.hint"))
                Spacer()
                Text("\(comment.count) / \(MeetingReplyOptions.commentLimit)").monospacedDigit()
            }
            .font(.app(.caption))
            .foregroundStyle(.secondary)
        }
    }

    private func setDefaultsIfNeeded() {
        guard !didSetDefaults else { return }
        didSetDefaults = true
        answersSeries = MeetingReplyScope.defaultsToSeries(event, in: calendarService.events)
        notifyOrganizer = calendarService.invitationNotifyOrganizerByDefault
    }

    /// "With a comment…" in the inbox column opened this card: show the comment field ready.
    private func takeCommentRequest() {
        guard calendarService.replyCommentRequestEventID == event.id else { return }
        calendarService.replyCommentRequestEventID = nil
        notifyOrganizer = true
        isCommenting = true
        commentFocused = true
    }

    @ViewBuilder
    private func rsvpButton(for option: RSVPOption) -> some View {
        let isActive = event.responseType == option.responseType
        let isSending = sendingAction == option.action
        let isDisabled = sendingAction != nil

        Button {
            send(option)
        } label: {
            HStack(spacing: 4) {
                if isSending {
                    ProgressView()
                        .controlSize(.mini)
                        .frame(width: 10, height: 10)
                } else {
                    Image(systemName: option.icon)
                        .font(.app(.caption, weight: .semibold))
                        .foregroundStyle(option.color)
                }
                Text(localization.tr(option.labelKey))
                    .font(.app(.footnote))
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(isActive ? option.color.opacity(0.15) : Color(nsColor: .controlBackgroundColor))
            .foregroundStyle(isActive ? option.color : Color(nsColor: .secondaryLabelColor))
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay {
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(
                        isActive ? option.color.opacity(0.5) : Color(nsColor: .separatorColor),
                        lineWidth: isActive ? 1.5 : 1
                    )
            }
            .opacity(isDisabled && !isSending ? 0.5 : 1)
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .help(localization.tr(option.labelKey))
        .accessibilityLabel(localization.tr(option.labelKey))
    }

    private func send(_ option: RSVPOption) {
        guard sendingAction == nil else { return }
        sendingAction = option.action
        feedbackState = .none
        let replyOptions = MeetingReplyOptions(
            series: event.isRecurring && answersSeries,
            notifyOrganizer: notifyOrganizer,
            comment: isCommenting ? comment : ""
        )

        Task {
            do {
                try await calendarService.reply(to: event, action: option.action, options: replyOptions)
                // The comment went out with this answer: the next answer starts without one.
                isCommenting = false
                comment = ""
                feedbackState = .success(
                    MeetingReplySummary.text(action: option.action, options: replyOptions, tr: { localization.tr($0) }),
                    silent: !replyOptions.notifyOrganizer
                )
                try? await Task.sleep(for: .seconds(2))
                feedbackState = .none
            } catch {
                feedbackState = .failure(rsvpFailureMessage(for: error))
                try? await Task.sleep(for: .seconds(5))
                feedbackState = .none
            }
            sendingAction = nil
        }
    }

    private func rsvpFailureMessage(for error: Error) -> String {
        if let calendarError = error as? CalendarProviderError, case .notSupported = calendarError {
            return localization.tr("meeting.rsvp.error.provider.not.supported")
        }
        // Not a failed send: there is nothing left to answer, so no "Failed to send" headline.
        if let calendarError = error as? CalendarProviderError, case .meetingCancelled = calendarError {
            return localization.tr("meeting.rsvp.error.cancelled")
        }
        let headline = localization.tr("meeting.rsvp.error.send.failed")
        guard let detail = rsvpFailureDetailLine(for: error), !detail.isEmpty else {
            return headline
        }
        return "\(headline)\n\(detail)"
    }

    /// Secondary line for diagnostics (e.g. EWS / HTTP reason); keep short for the popover.
    private func rsvpFailureDetailLine(for error: Error) -> String? {
        if error is CancellationError { return nil }
        if let localized = error as? LocalizedError, let d = localized.errorDescription?.trimmingCharacters(in: .whitespacesAndNewlines), !d.isEmpty {
            return String(d.prefix(240))
        }
        let raw = error.localizedDescription.trimmingCharacters(in: .whitespacesAndNewlines)
        if raw.isEmpty || Self.isGenericSystemFailureText(raw) { return nil }
        return String(raw.prefix(240))
    }

    private static func isGenericSystemFailureText(_ s: String) -> Bool {
        let lower = s.lowercased()
        if lower == "the operation couldn’t be completed." { return true }
        if lower == "the operation couldn't be completed." { return true }
        // Common CancellationError phrasing on Apple platforms
        if lower.contains("cancel") && (lower.contains("operation") || lower.contains("операц")) { return true }
        return false
    }
}
