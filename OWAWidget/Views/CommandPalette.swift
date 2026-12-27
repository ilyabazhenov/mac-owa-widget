import AppKit
import Combine
import SwiftUI

@MainActor
final class CommandPalette: ObservableObject {
    private var window: PaletteWindow?

    func close() {
        window?.orderOut(nil)
        window?.contentView = nil
        window = nil
    }

    func toggle(calendar: CalendarService, mail: MailService, people: ColleaguePresenceService,
                localization: LocalizationService) {
        guard window?.isVisible != true, !PresentationPrivacy.current().enabled else {
            close()
            return
        }
        let panel = PaletteWindow(contentRect: NSRect(x: 0, y: 0, width: 540, height: 408),
                                  styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .floating
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.dismiss = { [weak self, weak panel] in
            guard let self, self.window === panel else { return }
            self.close()
        }
        let view = PaletteContents(calendar: calendar, mail: mail, people: people,
                                   localization: localization, moves: panel.moves, dismiss: panel.dismiss)
        panel.contentView = NSHostingView(rootView: view.presentationShield())
        if let frame = NotificationScreenPolicy.current.resolve()?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x: frame.midX - panel.frame.width / 2, y: frame.midY - panel.frame.height / 2))
        } else {
            panel.center()
        }
        window = panel
        panel.makeKeyAndOrderFront(nil)
        #if DEBUG
        DebugTextLog.append("Command palette opened", to: "desktop.log")
        #endif
    }
}

private final class PaletteWindow: NSPanel {
    let moves = PassthroughSubject<Int, Never>()
    var dismiss: () -> Void = {}
    override var canBecomeKey: Bool { true }
    override func resignKey() {
        super.resignKey()
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.isKeyWindow else { return }
            self.dismiss()
        }
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty,
           (firstResponder as? NSTextView)?.hasMarkedText() != true {
            switch event.keyCode {
            case 53: dismiss(); return
            case 125: moves.send(1); return
            case 126: moves.send(-1); return
            default: break
            }
        }
        super.sendEvent(event)
    }
}

extension PaletteRow {
    static func mail(_ row: MailConversationSummary, folder: MailFolderRef) -> Self {
        Self(action: row.isSingleMessage ? .message(row.id, folder: folder) : .conversation(row.id, folder: folder),
             icon: "envelope", title: row.topic, detail: row.primarySender)
    }
}

extension MailService {
    var paletteMailRows: [PaletteRow] {
        guard isAvailable, allowsReaderActions else { return [] }
        var rows: [PaletteRow] = []
        if let mailWindow, mailWindow.mailbox == mailbox { rows = mailWindow.paletteRows }
        rows += latestUnread.map { PaletteRow.mail($0, folder: .distinguished(.inbox)) }
        rows += panelList.map { PaletteRow.mail($0, folder: panelFolder) }
        return rows
    }
}

private struct PaletteContents: View {
    @ObservedObject var calendar: CalendarService
    @ObservedObject var mail: MailService
    @ObservedObject var people: ColleaguePresenceService
    @ObservedObject var localization: LocalizationService
    let moves: PassthroughSubject<Int, Never>
    let dismiss: () -> Void

    @FocusState private var focused: Bool
    @State private var query = ""
    @State private var selected: PaletteAction?
    @State private var directory: [ResolvedAttendee] = []
    @State private var lookupFailed = false
    @State private var loading = false

    var body: some View {
        let search = PaletteSearch(query)
        let rows = results(search)
        let active = rows.first { $0.id == selected } ?? rows.first
        VStack(spacing: 0) {
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField(localization.tr("palette.placeholder"), text: $query)
                    .textFieldStyle(.plain)
                    .font(.title3)
                    .focused($focused)
                    .onSubmit { if let active { run(active.action) } }
                if loading { ProgressView().controlSize(.small) }
                Button("Esc", action: dismiss).buttonStyle(.borderless)
            }
            .padding(16)
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 2) {
                        if rows.isEmpty && !loading {
                            Text(localization.tr(lookupFailed ? "palette.failed" : "search.empty.title"))
                                .foregroundStyle(.secondary).padding()
                        }
                        ForEach(rows) { row in
                            Button { run(row.action) } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: row.icon).frame(width: 20)
                                    Text(row.title).lineLimit(1)
                                    Spacer(minLength: 4)
                                    Text(row.detail).lineLimit(1).font(.caption).foregroundStyle(.secondary)
                                    if row.id == active?.id { Image(systemName: "return") }
                                }
                                .padding(10)
                                .background(Color.accentColor.opacity(row.id == active?.id ? 0.18 : 0),
                                            in: RoundedRectangle(cornerRadius: 8))
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .id(row.id)
                        }
                    }
                    .padding(8)
                }
                .onChange(of: active?.id) { id in if let id { proxy.scrollTo(id) } }
            }
            Divider()
            Text(localization.tr("palette.hint")).font(.caption).foregroundStyle(.secondary).padding(10)
        }
        .frame(width: 540, height: 408)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        .onAppear { focused = true }
        .onChange(of: query) { _ in selected = nil }
        .onReceive(moves) { step in selected = PaletteSearch.moved(from: active?.id, by: step, in: rows) }
        .task(id: DirectoryRequest(query: search.directoryQuery, generation: calendar.providerGeneration)) {
            await lookup(search.directoryQuery)
        }
    }

    private struct DirectoryRequest: Equatable {
        let query: String?
        let generation: Int
    }

    private func lookup(_ text: String?) async {
        directory = []
        lookupFailed = false
        loading = false
        guard let text, people.isSupported else { return }
        loading = true
        do {
            try await Task.sleep(for: .milliseconds(350))
            guard !PresentationPrivacy.current().enabled else { return }
            let found = try await people.searchPeople(query: text)
            guard !Task.isCancelled else { return }
            directory = found
        } catch {
            guard !Task.isCancelled else { return }
            lookupFailed = true
        }
        loading = false
    }

    private func results(_ search: PaletteSearch) -> [PaletteRow] {
        var commands = [
            PaletteRow(action: .calendar, icon: "calendar", title: localization.tr("popover.calendar.title")),
            PaletteRow(action: .sync, icon: "arrow.clockwise", title: localization.tr("popover.sync.now"))
        ]
        if calendar.supportsMeetingCreation {
            commands.append(PaletteRow(action: .createMeeting, icon: "calendar.badge.plus", title: localization.tr("menu.new.meeting")))
        }
        if mail.isAvailable {
            commands.append(PaletteRow(action: .inbox, icon: "tray", title: localization.tr("mail.popover.open")))
            commands.append(PaletteRow(action: .compose, icon: "square.and.pencil", title: localization.tr("mail.compose.title.new")))
        }
        let now = Date()
        let events: [CalendarEvent] = search.peopleOnly ? [] : calendar.events.filter {
            !$0.isEffectivelyCancelled && $0.responseType != .declined && ($0.endDate > now || !search.text.isEmpty)
        }.sorted { lhs, rhs in
            let past = lhs.endDate <= now
            if past != (rhs.endDate <= now) { return !past }
            return past ? lhs.startDate > rhs.startDate : lhs.startDate < rhs.startDate
        }
        let meetings = events.map {
            PaletteRow(action: .event($0.id), icon: "calendar", title: $0.title,
                       detail: "",
                       keywords: ([$0.organizer ?? "", $0.location ?? ""] + $0.attendees).joined(separator: " "))
        }
        let contacts = people.colleagues + directory.map { WatchedColleague(attendee: $0) }
        let peopleRows = contacts.filter { !$0.email.isEmpty }.map {
            PaletteRow(action: .contact($0.email.lowercased()), icon: "person", title: $0.displayName, detail: $0.email)
        }
        var messages: [PaletteRow] = []
        if mail.isAvailable && !search.peopleOnly && !search.text.isEmpty {
            messages = mail.paletteMailRows
        }
        let hits = search.results(commands: commands, events: meetings, people: peopleRows, mail: messages,
                              searchMailboxTitle: mail.isAvailable ? localization.tr("palette.searchMail") : nil,
                              presenting: PresentationPrivacy.current().enabled)
        // Format at most five visible meeting dates, even for a very large calendar.
        return hits.map { hit in
            var row = hit
            if case .event(let id) = row.action, let event = events.first(where: { $0.id == id }) {
                row.detail = localization.formatDate(event.startDate, format: event.isAllDay ? "d MMM" : "d MMM HH:mm")
            }
            return row
        }
    }

    private func run(_ action: PaletteAction) {
        guard !PresentationPrivacy.current().enabled else { return }
        dismiss()
        switch action {
        case .calendar: MenuBarPopoverOpener.open()
        case .sync: calendar.syncNow()
        case .createMeeting: NotificationCenter.default.post(name: .openCreateMeetingShortcut, object: nil)
        case .inbox: NotificationCenter.default.post(name: .openMailShortcut, object: nil)
        case .event(let id):
            calendar.requestEventFocus(id)
            MenuBarPopoverOpener.open()
        case .contact(let email):
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(email, forType: .string)
        case .compose:
            NotificationCenter.default.post(name: .openBlankMessage, object: nil)
        case .conversation(let id, let folder): mail.open(conversationID: id, folder: folder)
        case .message(let id, let folder): mail.open(messageID: id, folder: folder)
        case .searchMailbox(let text): mail.openRequest = MailOpenRequest(conversationID: "", searchText: text)
        }
    }
}
