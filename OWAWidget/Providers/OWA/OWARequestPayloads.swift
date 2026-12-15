import Foundation

enum OWACalendarViewRequestPayload {
    static func make(
        start: Date,
        end: Date,
        serverTimeZone: OWAServerTimeZone,
        folderIdentifier: OWAFolderIdentifier?
    ) -> [String: Any] {
        let localFmt = serverTimeZone.wallTimeFormatter()
        return [
            "__type": "GetCalendarViewJsonRequest:#Exchange",
            "Header": commonHeader(timezoneID: serverTimeZone.windowsID),
            "Body": [
                "__type": "GetCalendarViewRequest:#Exchange",
                "CalendarId": calendarID(folderIdentifier: folderIdentifier),
                "RangeStart": localFmt.string(from: start),
                "RangeEnd": localFmt.string(from: end),
            ] as [String: Any],
        ]
    }

    private static func calendarID(folderIdentifier: OWAFolderIdentifier?) -> [String: Any] {
        if let folderIdentifier {
            var folder: [String: Any] = [
                "__type": "FolderId:#Exchange",
                "Id": folderIdentifier.id,
            ]
            if let changeKey = folderIdentifier.changeKey {
                folder["ChangeKey"] = changeKey
            }
            return [
                "__type": "TargetFolderId:#Exchange",
                "BaseFolderId": folder,
            ]
        }

        return [
            "__type": "TargetFolderId:#Exchange",
            "BaseFolderId": [
                "__type": "DistinguishedFolderId:#Exchange",
                "Id": "calendar",
            ] as [String: Any],
        ]
    }

    private static func commonHeader(timezoneID: String) -> [String: Any] {
        [
            "__type": "JsonRequestHeaders:#Exchange",
            "RequestServerVersion": "V2017_08_18",
            "TimeZoneContext": [
                "__type": "TimeZoneContext:#Exchange",
                "TimeZoneDefinition": [
                    "__type": "TimeZoneDefinitionType:#Exchange",
                    "Id": timezoneID,
                ] as [String: Any],
            ] as [String: Any],
        ]
    }
}

// MARK: - GetCalendarEvent (attendees)

enum OWAGetCalendarEventPayload {
    /// Mirrors the OWA web client's calendar peek request (`action=GetCalendarEvent`). `GetCalendarView`
    /// (the sync request) does not return attendee collections; `GetCalendarEvent` returns the full
    /// event — including `RequiredAttendees`/`OptionalAttendees` — for a single event id.
    /// Shape captured from a live corporate OWA HAR (Exchange 15.2.1748.10).
    static func make(itemId: String, changeKey: String?, timezoneID: String) -> [String: Any] {
        var eventId: [String: Any] = [
            "__type": "ItemId:#Exchange",
            "Id": itemId,
        ]
        if let changeKey {
            eventId["ChangeKey"] = changeKey
        }
        return [
            "__type": "GetCalendarEventJsonRequest:#Exchange",
            "Header": owaSharedHeader(timezoneID: timezoneID),
            "Body": [
                "__type": "GetCalendarEventRequest:#Exchange",
                "EventIds": [eventId],
                "ItemShape": [
                    "__type": "ItemResponseShape:#Exchange",
                    "BaseShape": "IdOnly",
                    "FilterHtmlContent": true,
                    "BlockExternalImagesIfSenderUntrusted": true,
                    "BlockContentFromUnknownSenders": false,
                    "AddBlankTargetToLinks": true,
                    "ClientSupportsIrm": true,
                    "FilterInlineSafetyTips": true,
                    "MaximumBodySize": 0,
                    "BodyType": "HTML",
                ] as [String: Any],
            ] as [String: Any],
        ]
    }
}

// MARK: - Shared helpers

private func owaSharedHeader(timezoneID: String, version: String = "V2017_08_18") -> [String: Any] {
    [
        "__type": "JsonRequestHeaders:#Exchange",
        "RequestServerVersion": version,
        "TimeZoneContext": [
            "__type": "TimeZoneContext:#Exchange",
            "TimeZoneDefinition": [
                "__type": "TimeZoneDefinitionType:#Exchange",
                "Id": timezoneID,
            ] as [String: Any],
        ] as [String: Any],
    ]
}

// MARK: - FindPeople

enum OWAFindPeoplePayload {
    /// Calendar compose attendee search from browser HAR (`tmp/owa-debug/FinePeopleRequestHARExample.txt`).
    /// **No `ParentFolderId`** — differs from GAL-bulk scripts; includes `AggregationRestriction`, `Context`, and
    /// `PersonaShape.AdditionalProperties`. Requires URL `…FindPeople&ID=-199&AC=1` and headers `X-OWA-ActionId` / `X-OWA-ActionName`.
    static func makeComposeCalendarHAR(query: String, timezoneID: String) -> [String: Any] {
        let aggregationRestriction: [String: Any] = [
            "__type": "RestrictionType:#Exchange",
            "Item": [
                "__type": "Or:#Exchange",
                "Items": [
                    [
                        "__type": "Exists:#Exchange",
                        "Item": [
                            "__type": "PropertyUri:#Exchange",
                            "FieldURI": "PersonaEmailAddress",
                        ] as [String: Any],
                    ],
                    [
                        "__type": "IsEqualTo:#Exchange",
                        "Item": [
                            "__type": "PropertyUri:#Exchange",
                            "FieldURI": "PersonaType",
                        ] as [String: Any],
                        "FieldURIOrConstant": [
                            "__type": "FieldURIOrConstantType:#Exchange",
                            "Item": [
                                "__type": "Constant:#Exchange",
                                "Value": "DistributionList",
                            ] as [String: Any],
                        ] as [String: Any],
                    ],
                ] as [Any],
            ] as [String: Any],
        ]
        let context: [[String: Any]] = [
            ["__type": "ContextProperty:#Exchange", "Key": "AppName", "Value": "OWA"],
            ["__type": "ContextProperty:#Exchange", "Key": "AppScenario", "Value": "Calendar"],
            ["__type": "ContextProperty:#Exchange", "Key": "ClientSessionId", "Value": ""],
        ]
        return [
            "__type": "FindPeopleJsonRequest:#Exchange",
            "Header": owaSharedHeader(timezoneID: timezoneID, version: "Exchange2013"),
            "Body": [
                "__type": "FindPeopleRequest:#Exchange",
                "IndexedPageItemView": [
                    "__type": "IndexedPageView:#Exchange",
                    "BasePoint": "Beginning",
                    "Offset": 0,
                ] as [String: Any],
                "QueryString": query,
                "AggregationRestriction": aggregationRestriction,
                "PersonaShape": [
                    "__type": "PersonaResponseShape:#Exchange",
                    "BaseShape": "Default",
                    "AdditionalProperties": [
                        ["__type": "PropertyUri:#Exchange", "FieldURI": "PersonaAttributions"],
                        ["__type": "PropertyUri:#Exchange", "FieldURI": "PersonaCompanyName"],
                        // Checked on a live server (2026-11-21): accepted here, `Title` and
                        // `OfficeLocationsArray` come back. `PersonaDepartment` is rejected with
                        // ErrorInvalidArgument and fails the whole search: do not add it.
                        ["__type": "PropertyUri:#Exchange", "FieldURI": "PersonaTitle"],
                        ["__type": "PropertyUri:#Exchange", "FieldURI": "PersonaOfficeLocations"],
                    ],
                ] as [String: Any],
                "ShouldResolveOneOffEmailAddress": true,
                "SearchPeopleSuggestionIndex": false,
                "Context": context,
            ] as [String: Any],
        ]
    }
}

// MARK: - GetOrganizationHierarchyForPersona

enum OWAOrgHierarchyPayload {
    /// The person card's "Organization" tab, from a browser HAR (2026-11-21). The browser sends it
    /// in the `X-OWA-UrlPostData` header with `GalObjectGuid`; the POST body and the address alone
    /// work as well (checked on a live server). No `Header`: the request is wrapped as below.
    static func make(email: String) -> [String: Any] {
        [
            "getOrganizationHierarchyForPersonaRequest": [
                "__type": "GetOrganizationHierarchyForPersonaRequest:#Exchange",
                "EmailAddress": [
                    "__type": "EmailAddress:#Exchange",
                    "EmailAddress": email,
                ] as [String: Any],
            ] as [String: Any],
        ]
    }
}

// MARK: - GetUserAvailabilityInternal

enum OWAUserAvailabilityPayload {
    static func make(emails: [String], start: Date, end: Date, serverTimeZone: OWAServerTimeZone) -> [String: Any] {
        let fmt = serverTimeZone.wallTimeFormatter()
        let mailboxes: [[String: Any]] = emails.map { email in
            [
                "__type": "MailboxData:#Exchange",
                "Email": [
                    "__type": "EmailAddress:#Exchange",
                    "Address": email,
                ] as [String: Any],
            ]
        }
        return [
            "request": [
                "__type": "GetUserAvailabilityInternalJsonRequest:#Exchange",
                "Header": owaSharedHeader(timezoneID: serverTimeZone.windowsID, version: "Exchange2013"),
                "Body": [
                    "__type": "GetUserAvailabilityRequest:#Exchange",
                    "MailboxDataArray": mailboxes,
                    "FreeBusyViewOptions": [
                        "__type": "FreeBusyViewOptions:#Exchange",
                        "MergedFreeBusyIntervalInMinutes": 30,
                        "RequestedView": "DetailedMerged",
                        "TimeWindow": [
                            "__type": "Duration:#Exchange",
                            "StartTime": fmt.string(from: start),
                            "EndTime": fmt.string(from: end),
                        ] as [String: Any],
                    ] as [String: Any],
                ] as [String: Any],
            ] as [String: Any],
        ]
    }
}

// MARK: - CreateCalendarEvent

enum OWACreateCalendarEventPayload {
    /// HTML for calendar item body (`RichTextHTML`), without the blank lines at its ends.
    static func calendarBodyHTML(_ agenda: RichText) -> String {
        let trimmed = agenda.trimmed()
        let inner = trimmed.isBlank ? "<div><br></div>" : RichTextHTML.fragment(trimmed)
        return "<html><head><meta http-equiv=\"Content-Type\" content=\"text/html; charset=UTF-8\">" +
            "</head><body dir=\"ltr\">\(inner)</body></html>"
    }

    /// Стандартный EWS-форматтер для дат в UTC: `yyyy-MM-dd'T'HH:mm:ss'Z'`.
    static func ewsDateFormatter() -> DateFormatter {
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.timeZone = TimeZone(identifier: "UTC")
        fmt.dateFormat = "yyyy-MM-dd'T'HH:mm:ss'Z'"
        return fmt
    }

    /// Чистый XML-эскейп для значений в EWS SOAP-payload.
    static func escapeXML(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    /// `CreateItem` for a meeting through OWA JSON, as OWA's calendar sends it
    /// (`CreateCalendarEvent`, HAR of Exchange 2019 on 2026-12-09): wall times in the zone the
    /// header names, `EnhancedLocation`, a fresh `ClientSeriesId`. That capture had no attendees;
    /// with them, invitations go out by `SendMeetingInvitations` as on EWS.
    static func createItemJSON(
        title: String,
        agenda: RichText,
        location: String,
        start: Date,
        end: Date,
        requiredAttendees: [ResolvedAttendee],
        optionalAttendees: [ResolvedAttendee] = [],
        timeZone: OWAServerTimeZone,
        clientSeriesID: String = UUID().uuidString.lowercased()
    ) -> [String: Any] {
        let wall = DateFormatter()
        wall.locale = Locale(identifier: "en_US_POSIX")
        wall.timeZone = timeZone.zone
        wall.dateFormat = "yyyy-MM-dd'T'HH:mm:ss.SSS"

        func attendees(_ list: [ResolvedAttendee]) -> [[String: Any]] {
            list.map { attendee in
                ["Mailbox": [
                    "Name": attendee.displayName,
                    "EmailAddress": attendee.email,
                    "RoutingType": "SMTP",
                    "MailboxType": "Mailbox",
                ]]
            }
        }

        var item: [String: Any] = [
            "__type": "CalendarItem:#Exchange",
            "ClientSeriesId": clientSeriesID,
            "Subject": title,
            "Body": [
                "__type": "BodyContentType:#Exchange",
                "BodyType": "HTML",
                "Value": agenda.isBlank ? "" : calendarBodyHTML(agenda),
            ] as [String: Any],
            "Sensitivity": "Normal",
            "ReminderIsSet": true,
            "ReminderMinutesBeforeStart": 15,
            "IsResponseRequested": true,
            "DoNotForwardMeeting": false,
            "IsAllDayEvent": false,
            "Start": wall.string(from: start),
            "End": wall.string(from: end),
            "FreeBusyType": "Busy",
            "Location": [
                "__type": "EnhancedLocation:#Exchange",
                "Annotation": "",
                "DisplayName": location.trimmingCharacters(in: .whitespacesAndNewlines),
                "PostalAddress": ["__type": "PersonaPostalAddress:#Exchange", "Type": "Business", "LocationSource": "None"],
            ] as [String: Any],
        ]
        if !requiredAttendees.isEmpty { item["RequiredAttendees"] = attendees(requiredAttendees) }
        if !optionalAttendees.isEmpty { item["OptionalAttendees"] = attendees(optionalAttendees) }

        return [
            "__type": "CreateItemJsonRequest:#Exchange",
            "Header": OWAMailPayloads.header(version: "V2017_08_18", timeZoneID: timeZone.windowsID),
            "Body": [
                "__type": "CreateItemRequest:#Exchange",
                "Items": [item],
                "ClientSupportsIrm": true,
                "SavedItemFolderId": [
                    "__type": "TargetFolderId:#Exchange",
                    "BaseFolderId": ["__type": "DistinguishedFolderId:#Exchange", "Id": "calendar"],
                ],
                "SendMeetingInvitations": requiredAttendees.isEmpty && optionalAttendees.isEmpty ? "SendToNone" : "SendToAllAndSaveCopy",
            ] as [String: Any],
        ]
    }

    /// Собирает SOAP-envelope для EWS `CreateItem` (приглашение на встречу).
    ///
    /// Чистая функция — без сети и без actor-зависимостей, чтобы покрывать
    /// тестами экранирование XML, порядок Required → Optional и защиту CDATA.
    static func createItemSOAP(
        title: String,
        agenda: RichText,
        location: String,
        start: Date,
        end: Date,
        requiredAttendees: [ResolvedAttendee],
        optionalAttendees: [ResolvedAttendee] = [],
        dateFormatter: DateFormatter? = nil
    ) -> String {
        let fmt = dateFormatter ?? ewsDateFormatter()

        func attendeesXML(_ list: [ResolvedAttendee]) -> String {
            list.map { a in
                "<t:Attendee><t:Mailbox><t:EmailAddress>\(escapeXML(a.email))</t:EmailAddress></t:Mailbox></t:Attendee>"
            }.joined()
        }

        // EWS schema order: RequiredAttendees must precede OptionalAttendees in CalendarItem.
        // Пустой `<t:RequiredAttendees/>` Exchange отвергает на схеме — поэтому при отсутствии
        // участников опускаем элемент полностью и превращаем CreateItem в обычный appointment.
        let requiredXML = requiredAttendees.isEmpty
            ? ""
            : "<t:RequiredAttendees>\(attendeesXML(requiredAttendees))</t:RequiredAttendees>"
        let optionalXML = optionalAttendees.isEmpty
            ? ""
            : "<t:OptionalAttendees>\(attendeesXML(optionalAttendees))</t:OptionalAttendees>"

        // SendToNone превращает запрос в self-only appointment без рассылки приглашений;
        // если есть хотя бы один участник — копируем приглашение всем и сохраняем в календарь.
        let sendDisposition = requiredAttendees.isEmpty && optionalAttendees.isEmpty
            ? "SendToNone"
            : "SendToAllAndSaveCopy"

        let bodyXML: String
        if agenda.isBlank {
            bodyXML = ""
        } else {
            // Text is escaped, so `]]>` cannot come from it; kept off CDATA all the same.
            let html = calendarBodyHTML(agenda).replacingOccurrences(of: "]]>", with: "]] >")
            bodyXML = "<t:Body BodyType=\"HTML\"><![CDATA[\(html)]]></t:Body>"
        }

        let trimmedLocation = location.trimmingCharacters(in: .whitespacesAndNewlines)
        let locationXML = trimmedLocation.isEmpty
            ? ""
            : "<t:Location>\(escapeXML(trimmedLocation))</t:Location>"

        return """
        <?xml version="1.0" encoding="utf-8"?>
        <soap:Envelope xmlns:soap="http://schemas.xmlsoap.org/soap/envelope/" \
        xmlns:t="http://schemas.microsoft.com/exchange/services/2006/types" \
        xmlns:m="http://schemas.microsoft.com/exchange/services/2006/messages">
          <soap:Header>
            <t:RequestServerVersion Version="Exchange2013_SP1"/>
            <t:TimeZoneContext><t:TimeZoneDefinition Id="UTC"/></t:TimeZoneContext>
          </soap:Header>
          <soap:Body>
            <m:CreateItem SendMeetingInvitations="\(sendDisposition)">
              <m:SavedItemFolderId><t:DistinguishedFolderId Id="calendar"/></m:SavedItemFolderId>
              <m:Items>
                <t:CalendarItem>
                  <t:Subject>\(escapeXML(title))</t:Subject>
                  \(bodyXML)
                  \(locationXML)
                  <t:Start>\(fmt.string(from: start))</t:Start>
                  <t:End>\(fmt.string(from: end))</t:End>
                  <t:IsReminderSet>true</t:IsReminderSet>
                  <t:ReminderMinutesBeforeStart>15</t:ReminderMinutesBeforeStart>
                  \(requiredXML)
                  \(optionalXML)
                </t:CalendarItem>
              </m:Items>
            </m:CreateItem>
          </soap:Body>
        </soap:Envelope>
        """
    }
}

// MARK: - GetCalendarEvent UID and attendees parsers

/// The meeting's Global Object ID (`UID`) from a `GetCalendarEvent` response, as the iCalendar
/// UID. The item is the object that has both `ItemId` and `UID`.
enum OWACalendarEventUIDParser {
    static func icalUID(fromJSONData data: Data) -> String? {
        guard let json = try? JSONSerialization.jsonObject(with: data) else { return nil }
        return find(in: json).flatMap(ExchangeGlobalObjectID.icalUID(fromHex:))
    }

    private static func find(in value: Any) -> String? {
        if let object = value as? [String: Any] {
            if object["ItemId"] != nil, let uid = object["UID"] as? String, !uid.isEmpty { return uid }
            for child in object.values {
                if let found = find(in: child) { return found }
            }
        } else if let array = value as? [Any] {
            for child in array {
                if let found = find(in: child) { return found }
            }
        }
        return nil
    }
}

/// Tolerant extractor for attendees out of a `GetCalendarEvent` response. The exact wrapper shape
/// varies by Exchange build, so we recursively locate `RequiredAttendees`/`OptionalAttendees`
/// wherever they sit and accept the several shapes OWA uses for the attendee list.
enum OWACalendarEventAttendeesParser {
    static func attendees(fromJSONData data: Data) -> [EventAttendee] {
        guard let json = try? JSONSerialization.jsonObject(with: data) else { return [] }
        var result: [EventAttendee] = []
        collect(in: json, into: &result)
        return result
    }

    private static func collect(in value: Any, into result: inout [EventAttendee]) {
        if let array = value as? [Any] {
            for element in array { collect(in: element, into: &result) }
            return
        }
        guard let dict = value as? [String: Any] else { return }

        if let required = dict["RequiredAttendees"] {
            result.append(contentsOf: parseContainer(required, kind: .required))
        }
        if let optional = dict["OptionalAttendees"] {
            result.append(contentsOf: parseContainer(optional, kind: .optional))
        }
        for (key, nested) in dict where key != "RequiredAttendees" && key != "OptionalAttendees" {
            collect(in: nested, into: &result)
        }
    }

    /// Accepts `{ "Attendee": [...] }`, `{ "Attendee": {...} }`, `[ {...} ]`, or a single attendee dict.
    private static func parseContainer(_ value: Any, kind: EventAttendeeKind) -> [EventAttendee] {
        if let dict = value as? [String: Any], let inner = dict["Attendee"] {
            return parseList(inner, kind: kind)
        }
        return parseList(value, kind: kind)
    }

    private static func parseList(_ value: Any, kind: EventAttendeeKind) -> [EventAttendee] {
        if let array = value as? [Any] {
            return array.compactMap { parseAttendee($0, kind: kind) }
        }
        if let single = parseAttendee(value, kind: kind) {
            return [single]
        }
        return []
    }

    private static func parseAttendee(_ value: Any, kind: EventAttendeeKind) -> EventAttendee? {
        guard let dict = value as? [String: Any] else { return nil }
        let mailbox = dict["Mailbox"] as? [String: Any]
        let name = (mailbox?["Name"] as? String ?? dict["Name"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let rawEmail = (mailbox?["EmailAddress"] as? String ?? dict["EmailAddress"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let email = (rawEmail?.isEmpty == false) ? rawEmail : nil
        let displayName = name.isEmpty ? (email ?? "") : name
        guard !displayName.isEmpty else { return nil }
        return EventAttendee(
            name: displayName,
            email: email,
            kind: kind,
            response: mapResponse(dict["ResponseType"] as? String)
        )
    }

    private static func mapResponse(_ raw: String?) -> MeetingResponseType {
        switch raw {
        case "Accept":    return .accepted
        case "Tentative": return .tentative
        case "Decline":   return .declined
        case "Organizer": return .organizer
        default:          return .notResponded
        }
    }
}

// MARK: - GetCalendarEvent attachments parser

/// `Attachments` of the meeting from a `GetCalendarEvent` response, parsed as an email's: the
/// entries have the same shape, and `GetFileAttachment` gives out either by `AttachmentId`.
/// No request of its own: checked live on Exchange 2019 (2026-12-15), `GetCalendarEvent` returns
/// the list unasked, an occurrence of a series its own one, and `GetCalendarView` the
/// `HasAttachments` flag. The item is the object that has both `ItemId` and `Attachments`.
/// `nil` without the field: the meeting has none, unless the flag says otherwise.
enum OWACalendarEventAttachmentsParser {
    static func attachments(fromJSONData data: Data) -> [MailAttachmentInfo]? {
        guard let json = try? JSONSerialization.jsonObject(with: data), let list = find(in: json) else { return nil }
        return list.compactMap(OWAMailParsers.attachment(from:))
    }

    private static func find(in value: Any) -> [[String: Any]]? {
        if let object = value as? [String: Any] {
            if object["ItemId"] != nil, let list = object["Attachments"] as? [[String: Any]] { return list }
            for child in object.values {
                if let found = find(in: child) { return found }
            }
        } else if let array = value as? [Any] {
            for child in array {
                if let found = find(in: child) { return found }
            }
        }
        return nil
    }
}

// MARK: - GetCalendarEvent body parser

/// Extracts the **full** meeting body from a `GetCalendarEvent` response.
///
/// `GetCalendarView` (the sync request) only ever returns `Preview`, which Exchange cuts at
/// exactly 255 characters — that cut is what users saw as a truncated agenda. The peek request
/// already used for attendees returns the complete body, so the description is recovered from
/// the very same response without an extra round trip.
///
/// Like the attendees parser this walks the payload instead of decoding a fixed shape: the
/// wrapper differs between Exchange builds, and the response envelope itself has a `Body` key
/// (the service response) that must not be mistaken for the item body — only dictionaries
/// carrying a `Value` string qualify.
enum OWACalendarEventBodyParser {

    struct ParsedBody: Equatable {
        let value: String
        let isHTML: Bool
    }

    /// Body fields in the order the provider prefers them: plain text first, HTML last.
    private static let fieldPriority = ["TextBody", "UniqueBody", "Body", "NormalizedBody"]

    /// Returns the body as plain text plus the original markup (the detail panel rebuilds real
    /// tables from it), or `nil` when the response carries no body at all.
    static func body(fromJSONData data: Data) -> (text: String, html: String?)? {
        guard let parsed = parse(fromJSONData: data) else { return nil }
        let isMarkup = parsed.isHTML || MeetingBodyHTMLConverter.looksLikeHTML(parsed.value)
        let text = isMarkup
            ? MeetingBodyHTMLConverter.plainText(from: parsed.value)
            : parsed.value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        return (text, isMarkup ? parsed.value : nil)
    }

    static func parse(fromJSONData data: Data) -> ParsedBody? {
        guard let json = try? JSONSerialization.jsonObject(with: data) else { return nil }
        var found: [String: ParsedBody] = [:]
        collect(in: json, into: &found)
        for field in fieldPriority {
            if let body = found[field] { return body }
        }
        return nil
    }

    private static func collect(in value: Any, into found: inout [String: ParsedBody]) {
        if let array = value as? [Any] {
            for element in array { collect(in: element, into: &found) }
            return
        }
        guard let dict = value as? [String: Any] else { return }

        for field in fieldPriority {
            guard found[field] == nil,
                  let candidate = dict[field] as? [String: Any],
                  let raw = candidate["Value"] as? String,
                  !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            let isHTML = (candidate["BodyType"] as? String)?.caseInsensitiveCompare("HTML") == .orderedSame
            found[field] = ParsedBody(value: raw, isHTML: isHTML)
        }

        for nested in dict.values { collect(in: nested, into: &found) }
    }
}

// MARK: - CalendarFolders parser

enum OWACalendarFoldersParser {
    static func defaultCalendarFolderIdentifier(from data: Data) -> OWAFolderIdentifier? {
        guard let json = try? JSONSerialization.jsonObject(with: data) else { return nil }
        let candidates = folderCandidates(in: json)

        return candidates.first { $0.isDefaultCalendar }?.identifier
            ?? candidates.first { $0.looksLikePrimaryCalendar }?.identifier
            ?? candidates.first?.identifier
    }

    private struct Candidate {
        let identifier: OWAFolderIdentifier
        let displayName: String?
        let distinguishedFolderID: String?
        let isDefaultFolder: Bool
        let isDefaultCalendar: Bool

        var looksLikePrimaryCalendar: Bool {
            let normalizedName = displayName?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return distinguishedFolderID == "calendar" || normalizedName == "calendar" || isDefaultFolder
        }
    }

    private static func folderCandidates(in value: Any) -> [Candidate] {
        if let dictionary = value as? [String: Any] {
            var candidates: [Candidate] = []

            if let folderID = dictionary["FolderId"] as? [String: Any],
               let id = folderID["Id"] as? String,
               !id.isEmpty {
                candidates.append(
                    Candidate(
                        identifier: OWAFolderIdentifier(id: id, changeKey: folderID["ChangeKey"] as? String),
                        displayName: dictionary["DisplayName"] as? String,
                        distinguishedFolderID: dictionary["DistinguishedFolderId"] as? String,
                        isDefaultFolder: dictionary["IsDefaultFolder"] as? Bool ?? false,
                        isDefaultCalendar: dictionary["IsDefaultCalendar"] as? Bool ?? false
                    )
                )
            }

            for nested in dictionary.values {
                candidates.append(contentsOf: folderCandidates(in: nested))
            }
            return candidates
        }

        if let array = value as? [Any] {
            return array.flatMap { folderCandidates(in: $0) }
        }

        return []
    }
}

// MARK: - RespondToMeeting

/// SOAP envelope for the EWS `CreateItem` that accepts, tentatively accepts or declines an
/// invitation.
///
/// Pure function for the same reason ``OWACreateCalendarEventPayload/createItemSOAP(title:agenda:location:start:end:requiredAttendees:optionalAttendees:dateFormatter:)``
/// is one: the escaping is the part worth testing, and it needs no network to test.
enum OWARespondToMeetingPayload {

    static func elementName(for action: MeetingResponseAction) -> String {
        switch action {
        case .accept:    "AcceptItem"
        case .tentative: "TentativelyAcceptItem"
        case .decline:   "DeclineItem"
        }
    }

    /// - Parameters:
    ///   - itemId: EWS item identifier, straight out of the server's own JSON.
    ///   - changeKey: EWS change key, same provenance. `nil` answers whatever version the server
    ///     holds now — the fallback when the one from the last sync went stale (see
    ///     ``isStaleChangeKeyCode(_:)``).
    ///
    /// Both are escaped. They are server-authored, which makes them attacker-controlled the moment
    /// the server is, and an unescaped `"` in an attribute is all it takes to add elements to the
    /// envelope this client signs its session to.
    static func soap(itemId: String, changeKey: String?, action: MeetingResponseAction) -> String {
        let element = elementName(for: action)
        let escapedItemId = OWACreateCalendarEventPayload.escapeXML(itemId)
        let changeKeyAttribute = changeKey.map { #" ChangeKey="\#(OWACreateCalendarEventPayload.escapeXML($0))""# } ?? ""

        return """
        <?xml version="1.0" encoding="utf-8"?>
        <soap:Envelope xmlns:soap="http://schemas.xmlsoap.org/soap/envelope/" \
        xmlns:t="http://schemas.microsoft.com/exchange/services/2006/types" \
        xmlns:m="http://schemas.microsoft.com/exchange/services/2006/messages">
          <soap:Header>
            <t:RequestServerVersion Version="Exchange2013_SP1"/>
          </soap:Header>
          <soap:Body>
            <m:CreateItem MessageDisposition="SendAndSaveCopy">
              <m:Items>
                <t:\(element)>
                  <t:ReferenceItemId Id="\(escapedItemId)"\(changeKeyAttribute)/>
                </t:\(element)>
              </m:Items>
            </m:CreateItem>
          </soap:Body>
        </soap:Envelope>
        """
    }

    /// Codes Exchange returns when the `ChangeKey` names a version of the item that is no longer
    /// current. Typical right after the organiser moves a meeting: applying the update and then
    /// processing the meeting request each bump the item's version, possibly after the sync that
    /// raised the alert.
    /// Exchange's refusal to answer a meeting the organizer has cancelled, one code per answer.
    /// It comes when the calendar here has not synced the cancellation yet.
    static func isCancelledMeetingCode(_ code: String) -> Bool {
        code == "ErrorCalendarIsCancelledForAccept"
            || code == "ErrorCalendarIsCancelledForTentative"
            || code == "ErrorCalendarIsCancelledForDecline"
    }

    static func isStaleChangeKeyCode(_ code: String) -> Bool {
        code == "ErrorIrresolvableConflict" || code == "ErrorStaleObject"
    }
}

// MARK: - Meeting removal

/// SOAP envelopes that take a meeting out of the calendar, one per ``MeetingRemovalMode``.
///
/// Pure functions, like ``OWARespondToMeetingPayload``: the ids are server-authored and the
/// message comes from an MCP client, so the escaping is what needs testing. Nothing is ever
/// hard-deleted: `DeleteItem` and the response objects move the item to Deleted Items, where the
/// user can still get it back.
enum OWAMeetingRemovalPayload {

    /// The EWS operation each mode posts, for the `SOAPAction` header.
    static func action(for mode: MeetingRemovalMode) -> String {
        switch mode {
        case .cancelForAttendees, .decline: "CreateItem"
        case .deleteSilently: "DeleteItem"
        }
    }

    /// The same through OWA JSON (`OWAClient.removeMeeting`), with the action to post. A decline
    /// is OWA's own `RespondToCalendarEvent` (`OWARespondToCalendarEventPayload`) and is not here.
    static func json(itemId: String, changeKey: String?, mode: MeetingRemovalMode, message: String, timeZoneID: String) -> (action: String, payload: [String: Any])? {
        var id: [String: Any] = ["__type": "ItemId:#Exchange", "Id": itemId]
        if let changeKey { id["ChangeKey"] = changeKey }
        let text = message.trimmingCharacters(in: .whitespacesAndNewlines)
        let header = OWAMailPayloads.header(version: OWAMailPayloads.sendingVersion, timeZoneID: timeZoneID)
        switch mode {
        case .cancelForAttendees:
            var cancel: [String: Any] = ["__type": "CancelCalendarItem:#Exchange", "ReferenceItemId": id]
            if !text.isEmpty {
                cancel["NewBodyContent"] = ["__type": "BodyContentType:#Exchange", "BodyType": "Text", "Value": text]
            }
            return ("CreateItem", [
                "__type": "CreateItemJsonRequest:#Exchange",
                "Header": header,
                "Body": [
                    "__type": "CreateItemRequest:#Exchange",
                    "Items": [cancel],
                    "MessageDisposition": "SendAndSaveCopy",
                    "ClientSupportsIrm": true,
                ] as [String: Any],
            ])
        case .deleteSilently:
            return ("DeleteItem", [
                "__type": "DeleteItemJsonRequest:#Exchange",
                "Header": header,
                "Body": [
                    "__type": "DeleteItemRequest:#Exchange",
                    "ItemIds": [id],
                    "DeleteType": "MoveToDeletedItems",
                    "SendMeetingCancellations": "SendToNone",
                    "AffectedTaskOccurrences": "AllOccurrences",
                    "SuppressReadReceipts": true,
                ] as [String: Any],
            ])
        case .decline:
            return nil
        }
    }

    /// - Parameter message: plain text for the attendees (`cancelForAttendees`) or the organizer
    ///   (`decline`); ignored by `deleteSilently`, which tells nobody. Empty means none.
    static func soap(itemId: String, changeKey: String?, mode: MeetingRemovalMode, message: String) -> String {
        let escape = OWACreateCalendarEventPayload.escapeXML
        let changeKeyAttribute = changeKey.map { #" ChangeKey="\#(escape($0))""# } ?? ""
        let reference = #"<t:ReferenceItemId Id="\#(escape(itemId))"\#(changeKeyAttribute)/>"#
        let text = message.trimmingCharacters(in: .whitespacesAndNewlines)

        let body: String
        switch mode {
        case .cancelForAttendees:
            // SmartResponseType: NewBodyContent follows ReferenceItemId.
            let content = text.isEmpty ? "" : #"<t:NewBodyContent BodyType="Text">\#(escape(text))</t:NewBodyContent>"#
            body = """
            <m:CreateItem MessageDisposition="SendAndSaveCopy">
              <m:Items>
                <t:CancelCalendarItem>\(reference)\(content)</t:CancelCalendarItem>
              </m:Items>
            </m:CreateItem>
            """
        case .decline:
            // ResponseObjectType: the item's own Body precedes ReferenceItemId.
            let content = text.isEmpty ? "" : #"<t:Body BodyType="Text">\#(escape(text))</t:Body>"#
            body = """
            <m:CreateItem MessageDisposition="SendAndSaveCopy">
              <m:Items>
                <t:DeclineItem>\(content)\(reference)</t:DeclineItem>
              </m:Items>
            </m:CreateItem>
            """
        case .deleteSilently:
            // `AffectedTaskOccurrences` is required by the schema for every DeleteItem and only
            // matters for tasks. An occurrence id deletes that occurrence alone.
            let itemID = #"<t:ItemId Id="\#(escape(itemId))"\#(changeKeyAttribute)/>"#
            body = """
            <m:DeleteItem DeleteType="MoveToDeletedItems" SendMeetingCancellations="SendToNone" AffectedTaskOccurrences="AllOccurrences">
              <m:ItemIds>\(itemID)</m:ItemIds>
            </m:DeleteItem>
            """
        }

        return """
        <?xml version="1.0" encoding="utf-8"?>
        <soap:Envelope xmlns:soap="http://schemas.xmlsoap.org/soap/envelope/" \
        xmlns:t="http://schemas.microsoft.com/exchange/services/2006/types" \
        xmlns:m="http://schemas.microsoft.com/exchange/services/2006/messages">
          <soap:Header>
            <t:RequestServerVersion Version="Exchange2013_SP1"/>
          </soap:Header>
          <soap:Body>
        \(body)
          </soap:Body>
        </soap:Envelope>
        """
    }
}
