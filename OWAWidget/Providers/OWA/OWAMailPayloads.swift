import Foundation

/// Request bodies for the mail actions of OWA's `service.svc`, reproduced from HAR captures of
/// Exchange 2019 (15.2.2562) OWA. Pure functions: no network, no actor state.
///
/// The dictionaries go through `OWAClient.serializeJSONTypeFirst`: .NET's JSON serializer needs
/// `__type` before any other property wherever the declared type is abstract.
enum OWAMailPayloads {
    /// OWA asks for this many recipients per message; `RecipientCounts` tells how many there were.
    static let maximumRecipientsToReturn = 20
    /// For reading back a draft before it is sent: every recipient, or the check means nothing.
    static let maximumRecipientsForReview = 1000
    /// The server cuts bodies past this size (bytes).
    static let maximumBodySize = 2_097_152
    /// The body a read mark's conversation request asks for: it needs the messages, not their text.
    static let markingBodySize = 1_024
    /// One transparent pixel: the server swaps it in for every inline image it does not serve.
    static let blankInlineImage = "data:image/gif;base64,R0lGODlhAQABAIAAAAAAAP///yH5BAEAAAEALAAAAAABAAEAAAIBTAA7"
    /// Scopes the server's CSS rewriting of a message body to our container.
    static let cssScopeClassName = "rps_owaw"
    static let pageSize = 25
    static let searchResultsCap = 250

    // MARK: - Common pieces

    static func header(version: String, timeZoneID: String) -> [String: Any] {
        [
            "__type": "JsonRequestHeaders:#Exchange",
            "RequestServerVersion": version,
            "TimeZoneContext": [
                "__type": "TimeZoneContext:#Exchange",
                "TimeZoneDefinition": ["__type": "TimeZoneDefinitionType:#Exchange", "Id": timeZoneID],
            ],
        ]
    }

    static func folderID(_ id: String) -> [String: Any] {
        ["__type": "FolderId:#Exchange", "Id": id]
    }

    static func distinguishedFolderID(_ folder: MailDistinguishedFolder) -> [String: Any] {
        ["__type": "DistinguishedFolderId:#Exchange", "Id": folder.rawValue]
    }

    static func folderReference(_ scope: MailSearchScope) -> [String: Any] {
        switch scope {
        case .mailbox: distinguishedFolderID(.msgfolderroot)
        case .distinguished(let folder): distinguishedFolderID(folder)
        case .folder(let id): folderID(id)
        }
    }

    static func itemID(_ ref: MailItemRef) -> [String: Any] {
        var value: [String: Any] = ["__type": "ItemId:#Exchange", "Id": ref.id]
        if let changeKey = ref.changeKey { value["ChangeKey"] = changeKey }
        return value
    }

    static func propertyURI(_ field: String) -> [String: Any] {
        ["__type": "PropertyUri:#Exchange", "FieldURI": field]
    }

    static func sort(_ fields: [String]) -> [[String: Any]] {
        fields.map { ["__type": "SortResults:#Exchange", "Order": "Descending", "Path": propertyURI($0)] }
    }

    /// The item shape OWA uses to read message bodies. The JavaScript hooks the browser passes
    /// (`InlineImageUrlOnLoadTemplate`, `InlineImageCustomDataTemplate`) are left out on purpose:
    /// the reader here runs no script.
    static func readingItemShape(forConversation: Bool, maximumRecipients: Int = maximumRecipientsToReturn) -> [String: Any] {
        var shape: [String: Any] = [
            "__type": "ItemResponseShape:#Exchange",
            "BaseShape": "IdOnly",
            "FilterHtmlContent": true,
            "BlockExternalImagesIfSenderUntrusted": true,
            "BlockContentFromUnknownSenders": false,
            "AddBlankTargetToLinks": true,
            "ClientSupportsIrm": true,
            "InlineImageUrlTemplate": blankInlineImage,
            "FilterInlineSafetyTips": true,
            "MaximumBodySize": maximumBodySize,
            "MaximumRecipientsToReturn": maximumRecipients,
            "CssScopeClassName": cssScopeClassName,
        ]
        if forConversation {
            shape["ExcludeBindForInlineAttachments"] = true
            shape["CalculateOnlyFirstBody"] = true
        }
        return shape
    }

    static func seekPaging(after instanceKey: String, keyField: String, count: Int) -> [String: Any] {
        [
            "__type": "SeekToConditionPageView:#Exchange",
            "BasePoint": "Beginning",
            "Condition": [
                "__type": "RestrictionType:#Exchange",
                "Item": [
                    "__type": "IsEqualTo:#Exchange",
                    "Item": propertyURI(keyField),
                    "FieldURIOrConstant": [
                        "__type": "FieldURIOrConstantType:#Exchange",
                        "Item": ["__type": "Constant:#Exchange", "Value": instanceKey],
                    ],
                ],
            ],
            "MaxEntriesReturned": count,
        ]
    }

    // MARK: - Folders

    static func getFolder(folders: [[String: Any]], withNames: Bool, timeZoneID: String) -> [String: Any] {
        var additional = [propertyURI("UnreadCount"), propertyURI("TotalCount")]
        if withNames {
            additional.append(propertyURI("DisplayName"))
            additional.append(propertyURI("ParentFolderId"))
            additional.append(propertyURI("ChildFolderCount"))
        }
        return [
            "__type": "GetFolderJsonRequest:#Exchange",
            "Header": header(version: "Exchange2013", timeZoneID: timeZoneID),
            "Body": [
                "__type": "GetFolderRequest:#Exchange",
                "FolderShape": [
                    "__type": "FolderResponseShape:#Exchange",
                    "BaseShape": "IdOnly",
                    "AdditionalProperties": additional,
                ],
                "FolderIds": folders,
                "ShapeName": NSNull(),
            ],
        ]
    }

    // MARK: - Lists

    static func findConversation(
        folder: [String: Any],
        cursor: MailListCursor,
        filter: MailListFilter,
        sentItems: Bool,
        count: Int = pageSize,
        timeZoneID: String
    ) -> [String: Any] {
        let paging: [String: Any]
        switch cursor {
        case .first:
            paging = [
                "__type": "IndexedPageView:#Exchange",
                "BasePoint": "Beginning",
                "Offset": 0,
                "MaxEntriesReturned": count,
            ]
        case .after(let key):
            paging = seekPaging(after: key, keyField: "ConversationInstanceKey", count: count)
        }
        return [
            "__type": "FindConversationJsonRequest:#Exchange",
            "Header": header(version: "V2016_02_03", timeZoneID: timeZoneID),
            "Body": [
                "__type": "FindConversationRequest:#Exchange",
                "ParentFolderId": ["__type": "TargetFolderId:#Exchange", "BaseFolderId": folder],
                "ConversationShape": ["__type": "ConversationResponseShape:#Exchange", "BaseShape": "IdOnly"],
                "ShapeName": sentItems ? "ConversationSentItemsListView" : "ConversationListView",
                "Paging": paging,
                "ViewFilter": filter.rawValue,
                "FocusedViewFilter": -1,
                "SortOrder": sort(["ConversationLastDeliveryOrRenewTime", "ConversationLastDeliveryTime"]),
            ],
        ]
    }

    static func findItem(
        folder: [String: Any],
        cursor: MailListCursor,
        filter: MailListFilter,
        count: Int = pageSize,
        timeZoneID: String
    ) -> [String: Any] {
        let paging: [String: Any]
        switch cursor {
        case .first:
            paging = [
                "__type": "IndexedPageView:#Exchange",
                "BasePoint": "Beginning",
                "Offset": 0,
                "MaxEntriesReturned": count,
            ]
        case .after(let key):
            paging = seekPaging(after: key, keyField: "InstanceKey", count: count)
        }
        return [
            "__type": "FindItemJsonRequest:#Exchange",
            "Header": header(version: "Exchange2016", timeZoneID: timeZoneID),
            "Body": [
                "__type": "FindItemRequest:#Exchange",
                "ItemShape": ["__type": "ItemResponseShape:#Exchange", "BaseShape": "IdOnly"],
                "ParentFolderIds": [folder],
                "Traversal": "Shallow",
                "Paging": paging,
                "ViewFilter": filter.rawValue,
                "IsWarmUpSearch": false,
                "FocusedViewFilter": -1,
                "Grouping": NSNull(),
                "ShapeName": "MailListItem",
                "SortOrder": sort(["ReceivedOrRenewTime", "DateTimeReceived"]),
            ],
        ]
    }

    // MARK: - Reading

    static func getConversationItems(
        conversationID: String,
        foldersToIgnore: [String],
        maxItems: Int = 20,
        timeZoneID: String
    ) -> [String: Any] {
        getConversationItems(conversationIDs: [conversationID], foldersToIgnore: foldersToIgnore, maxItems: maxItems, timeZoneID: timeZoneID)
    }

    /// Several conversations in one request; the response has one item per conversation, in
    /// order. `maximumBodySize` caps the one body each conversation carries (its newest message).
    static func getConversationItems(
        conversationIDs: [String],
        foldersToIgnore: [String],
        maxItems: Int = 20,
        maximumBodySize: Int = maximumBodySize,
        timeZoneID: String
    ) -> [String: Any] {
        var shape = readingItemShape(forConversation: true)
        shape["MaximumBodySize"] = maximumBodySize
        return [
            "__type": "GetConversationItemsJsonRequest:#Exchange",
            "Header": header(version: "V2017_08_18", timeZoneID: timeZoneID),
            "Body": [
                "__type": "GetConversationItemsRequest:#Exchange",
                "Conversations": conversationIDs.map { id in [
                    "__type": "ConversationRequestType:#Exchange",
                    "ConversationId": ["__type": "ItemId:#Exchange", "Id": id],
                    "SyncState": "",
                ] as [String: Any] },
                "ItemShape": shape,
                "ShapeName": "ItemPart",
                "SortOrder": "DateOrderDescending",
                "MaxItemsToReturn": maxItems,
                "FoldersToIgnore": foldersToIgnore.map(folderID),
            ],
        ]
    }

    static func getItem(_ ref: MailItemRef, timeZoneID: String, allRecipients: Bool = false) -> [String: Any] {
        [
            "__type": "GetItemJsonRequest:#Exchange",
            "Header": header(version: "V2017_08_18", timeZoneID: timeZoneID),
            "Body": [
                "__type": "GetItemRequest:#Exchange",
                "ItemShape": readingItemShape(forConversation: false, maximumRecipients: allRecipients ? maximumRecipientsForReview : maximumRecipientsToReturn),
                "ItemIds": [itemID(ref)],
                "ShapeName": "ItemNormalizedBody",
                "InternetMessageId": NSNull(),
            ],
        ]
    }

    // MARK: - Changes in the user's own mailbox

    static func updateItem(_ target: MailItemTarget, update: MailItemUpdate, timeZoneID: String) -> [String: Any] {
        updateItems([target], update: update, timeZoneID: timeZoneID)
    }

    /// The `__type` of the item a change carries. `Message` is what OWA sends, and for `IsRead`
    /// it binds every message, invitations included. A flag or categories on a meeting message
    /// sent as `Message` fail with `ErrorItemNotFound` ("ID type 9; actual type 12"), and OWA's
    /// JSON does not deserialize `MeetingRequestMessage` and its kin there (HTTP 500 "Cannot
    /// deserialize UpdateItemJsonRequest"): those go as the base `Item`, which holds both fields.
    static func itemType(for update: MailItemUpdate, kind: MailItemKind) -> String {
        switch update {
        case .isRead: "Message:#Exchange"
        case .flag, .categories: kind.isMeetingMessage ? "Item:#Exchange" : "Message:#Exchange"
        }
    }

    /// One `UpdateItem` for several messages: an `ItemChange` per message, each with the type
    /// `itemType(for:kind:)` gives it.
    static func updateItems(_ targets: [MailItemTarget], update: MailItemUpdate, timeZoneID: String) -> [String: Any] {
        let field: String
        let value: (String, Any)
        switch update {
        case .isRead(let isRead):
            field = "IsRead"
            value = ("IsRead", isRead)
        case .categories(let names):
            field = "Categories"
            value = ("Categories", names)
        case .flag(let status):
            field = "Flag"
            value = ("Flag", ["__type": "FlagType:#Exchange", "FlagStatus": status.rawValue])
        }
        return [
            "__type": "UpdateItemJsonRequest:#Exchange",
            "Header": header(version: "Exchange2015", timeZoneID: timeZoneID),
            "Body": [
                "__type": "UpdateItemRequest:#Exchange",
                "ItemChanges": targets.map { target in [
                    "__type": "ItemChange:#Exchange",
                    "Updates": [[
                        "__type": "SetItemField:#Exchange",
                        "Path": propertyURI(field),
                        "Item": ["__type": itemType(for: update, kind: target.kind), value.0: value.1] as [String: Any],
                    ]],
                    "ItemId": itemID(target.ref),
                ] as [String: Any] },
                "ConflictResolution": "AlwaysOverwrite",
                "ClientSupportsIrm": true,
                "SendCalendarInvitationsOrCancellations": "SendToNone",
                "MessageDisposition": "SaveOnly",
                // Never send a read receipt: OWA itself passes `true` for read-state changes, and a
                // sender who asked for one learns nothing from this client.
                "SuppressReadReceipts": true,
                "OutboundCharset": "AlwaysUTF8",
                "PromoteEmojiContentToInlineAttachmentsCount": 0,
                "UnpromotedInlineImageCount": 0,
            ],
        ]
    }

    static func moveItems(_ refs: [MailItemRef], to folder: [String: Any], timeZoneID: String) -> [String: Any] {
        [
            "__type": "MoveItemJsonRequest:#Exchange",
            "Header": header(version: "Exchange2013", timeZoneID: timeZoneID),
            "Body": [
                "__type": "MoveItemRequest:#Exchange",
                "ItemIds": refs.map { ["__type": "ItemId:#Exchange", "Id": $0.id] },
                "ToFolderId": ["__type": "TargetFolderId:#Exchange", "BaseFolderId": folder],
            ],
        ]
    }

    // MARK: - Search

    static func searchScope(_ scope: MailSearchScope) -> [[String: Any]] {
        [[
            "__type": "PrimaryMailboxSearchScopeType:#Exchange",
            "FolderScope": ["__type": "SearchFolderScopeType:#Exchange", "BaseFolderId": folderReference(scope)],
        ]]
    }

    static func startSearchSession(sessionID: String, scope: MailSearchScope, timeZoneID: String) -> [String: Any] {
        [
            "__type": "StartSearchSessionJsonRequest:#Exchange",
            "Header": header(version: "Exchange2013", timeZoneID: timeZoneID),
            "Body": [
                "__type": "StartSearchSessionRequest:#Exchange",
                "SearchSessionId": sessionID,
                "WarmupOptions": 16_777_215,
                "SuggestionTypes": 1,
                "SearchScope": searchScope(scope),
                "IdFormat": "EwsId",
                "ApplicationId": "Owa",
            ],
        ]
    }

    static func endSearchSession(sessionID: String, timeZoneID: String) -> [String: Any] {
        [
            "__type": "EndSearchSessionJsonRequest:#Exchange",
            "Header": header(version: "Exchange2013", timeZoneID: timeZoneID),
            "Body": ["__type": "EndSearchSessionRequest:#Exchange", "SearchSessionId": sessionID],
        ]
    }

    /// Refiner queries for the filters of `query`: several of them mean "and". So a sender goes
    /// as a refiner only alone: two sender refiners ask for mail from both at once and find
    /// nothing (checked live 2026-11-23); several senders go into the query as `OR` instead.
    static func refinerQueries(for query: MailSearchQuery) -> [String] {
        var queries = query.from.count == 1 ? [sender(query.from[0], prefix: "ShallowRefiner::SearchScope:")] : []
        if let has = query.hasAttachments {
            queries.append("ShallowRefiner::SearchScope:hasattachment:\(has ? "true" : "false")")
        }
        if let folder = query.folderRefinerID {
            queries.append("ShallowRefiner::SearchScope:folderid:\(folder)")
        }
        return queries
    }

    /// The `Query` of a search. Exchange answers an empty query with an empty page (and
    /// `MoreResultsAvailable`), whatever the refiners and restrictions say: they only narrow what
    /// the query found (checked live 2026-11-22 — `from`, `hasattachment` and dates alone found
    /// nothing; the same conditions as KQL in the query found the mail). So a search by filters
    /// alone writes them into the query; refiners and the date restriction still go as before.
    ///
    /// Several senders are an `OR` group in the query whether or not there are words (see
    /// `refinerQueries`); words that hold their own `OR` are put in brackets first.
    static func queryText(for query: MailSearchQuery, calendar: Calendar) -> String {
        let text = query.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let senders = query.from.map { sender($0) }
        guard text.isEmpty else {
            guard senders.count > 1 else { return text }
            let words = text.split(whereSeparator: \.isWhitespace).contains("OR") ? "(\(text))" : text
            return words + " (" + senders.joined(separator: " OR ") + ")"
        }
        var parts: [String] = []
        if senders.count == 1 {
            parts.append(senders[0])
        } else if senders.count > 1 {
            parts.append("(" + senders.joined(separator: " OR ") + ")")
        }
        if let has = query.hasAttachments { parts.append("hasattachment:\(has ? "true" : "false")") }
        if parts.isEmpty {
            // Dates or a folder alone: any query that matches everything the restriction keeps.
            if let from = query.receivedFrom {
                parts.append("received>=\(searchDay(calendar.startOfDay(for: from), calendar))")
            } else if let to = query.receivedTo {
                let next = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: to)) ?? to
                parts.append("received<=\(searchDay(next, calendar))")
            } else {
                parts.append("received>=1900-01-01")
            }
        }
        return parts.joined(separator: " ")
    }

    /// `from:"address"` in KQL, quotes taken out of the address.
    private static func sender(_ address: String, prefix: String = "") -> String {
        prefix + "from:\"" + address.replacingOccurrences(of: "\"", with: "") + "\""
    }

    private static func searchDay(_ date: Date, _ calendar: Calendar) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// Day bounds as OWA sends them: bare dates, the upper one the day *after* the last day.
    static func dateRestriction(from: Date?, to: Date?, calendar: Calendar) -> [String: Any]? {
        func day(_ date: Date) -> String { searchDay(date, calendar) }
        func condition(_ type: String, _ value: String) -> [String: Any] {
            [
                "__type": "\(type):#Exchange",
                "Item": propertyURI("DateTimeReceived"),
                "FieldURIOrConstant": [
                    "__type": "FieldURIOrConstantType:#Exchange",
                    "Item": ["__type": "Constant:#Exchange", "Value": value],
                ],
            ]
        }
        var items: [[String: Any]] = []
        if let to {
            let next = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: to)) ?? to
            items.append(condition("IsLessThanOrEqualTo", day(next)))
        }
        if let from {
            items.append(condition("IsGreaterThanOrEqualTo", day(calendar.startOfDay(for: from))))
        }
        guard !items.isEmpty else { return nil }
        let inner: [String: Any] = items.count == 1 ? items[0] : ["__type": "And:#Exchange", "Items": items]
        return ["__type": "RestrictionType:#Exchange", "Item": inner]
    }

    static func executeSearch(
        sessionID: String,
        query: MailSearchQuery,
        offset: Int,
        count: Int,
        calendar: Calendar,
        timeZoneID: String
    ) -> [String: Any] {
        let refiners = refinerQueries(for: query).map { ["__type": "DynamicRefinerQueryType:#Exchange", "RefinerQuery": $0] }
        return [
            "__type": "ExecuteSearchJsonRequest:#Exchange",
            "Header": header(version: "V2016_06_15", timeZoneID: timeZoneID),
            "Body": [
                "__type": "ExecuteSearchRequest:#Exchange",
                "ApplicationId": "Owa",
                "SearchSessionId": sessionID,
                "SearchScope": searchScope(query.scope),
                "Query": queryText(for: query, calendar: calendar),
                "SearchRefiners": refiners.isEmpty ? NSNull() : refiners,
                "SearchRestrictions": dateRestriction(from: query.receivedFrom, to: query.receivedTo, calendar: calendar) ?? NSNull(),
                "IdFormat": "EwsId",
                // Only the first page: the server computes them over the whole result set.
                "RetrieveRefiners": offset == 0,
                "MaxRefinersCountPerRefinerType": 5,
                "ItemTypes": query.asMessages ? "MailItems" : "MailConversations",
                "ResultRowOffset": offset,
                "ResultRowCount": count,
                "MaxResultsCountHint": searchResultsCap,
                "MaxPreviewLength": 60,
                "PropertySetName": "Owa16",
                "SortOrder": "DateTime",
                "IncludeDeleted": true,
                "Scenario": "MailSearch",
            ],
        ]
    }

    // MARK: - Sending (EWS SOAP)

    /// The text typed by the user, as the HTML body of an outgoing message (`RichTextHTML`):
    /// nothing the user typed is interpreted as markup. Each U+FFFC becomes the next of
    /// `inlineImages` by its `cid:`; one with no picture left is dropped.
    static func outgoingBodyHTML(_ body: RichText, inlineImages: [MailInlineImage] = []) -> String {
        wrappedHTML(RichTextHTML.fragment(body, inlineImages: inlineImages))
    }

    private static func messageBody(_ outgoing: MailOutgoing) -> String {
        if outgoing.bodyFormat == .text {
            return outgoing.body.text + (outgoing.signature.map { "\n\n" + $0.text } ?? "")
        }
        if let signature = outgoing.signature {
            let fragment = outgoing.formattedBody?.fragment ?? RichTextHTML.fragment(outgoing.body, inlineImages: outgoing.inlineImages)
            return wrappedHTML(fragment + "<br><br>" + signature.fragment)
        }
        if let formatted = outgoing.formattedBody { return wrappedHTML(formatted.fragment) }
        return outgoingBodyHTML(outgoing.body, inlineImages: outgoing.inlineImages)
    }

    private static func wrappedHTML(_ fragment: String) -> String {
        let inner = fragment == "<div><br></div>" ? "<br>" : fragment
        return "<html><head><meta http-equiv=\"Content-Type\" content=\"text/html; charset=UTF-8\"></head>"
            + "<body dir=\"auto\"><div style=\"font-family: Calibri, Arial, sans-serif; font-size: 11pt;\">\(inner)</div></body></html>"
    }

    private static func recipientsXML(_ element: String, _ addresses: [String]) -> String {
        guard !addresses.isEmpty else { return "" }
        let mailboxes = addresses.map {
            "<t:Mailbox><t:EmailAddress>\(OWACreateCalendarEventPayload.escapeXML($0))</t:EmailAddress></t:Mailbox>"
        }.joined()
        return "<t:\(element)>\(mailboxes)</t:\(element)>"
    }

    /// `CreateItem` for a new message, a reply, a reply-all or a forward. Exchange quotes the
    /// original message and keeps a forward's attachments itself.
    ///
    /// Element order follows the EWS schema: `Subject` (ItemType) before the recipients
    /// (MessageType) before `ReferenceItemId` and `NewBodyContent` (SmartResponseType).
    static func createMessageSOAP(_ outgoing: MailOutgoing) -> String {
        let disposition = outgoing.send ? "SendAndSaveCopy" : "SaveOnly"
        let savedFolder = outgoing.send ? "sentitems" : "drafts"
        let html = messageBody(outgoing).replacingOccurrences(of: "]]>", with: "]]]]><![CDATA[>")
        let subject = outgoing.subject.trimmingCharacters(in: .whitespacesAndNewlines)
        let subjectXML = subject.isEmpty ? "" : "<t:Subject>\(OWACreateCalendarEventPayload.escapeXML(subject))</t:Subject>"
        let recipients = recipientsXML("ToRecipients", outgoing.to) + recipientsXML("CcRecipients", outgoing.cc)

        let itemXML: String
        if outgoing.kind == .new || outgoing.reference == nil {
            itemXML = """
            <t:Message>\(subjectXML)<t:Body BodyType="\(outgoing.bodyFormat.rawValue)"><![CDATA[\(html)]]></t:Body>\(recipients)</t:Message>
            """
        } else {
            let element: String = switch outgoing.kind {
            case .reply: "ReplyToItem"
            case .replyAll: "ReplyAllToItem"
            case .forward, .new: "ForwardItem"
            }
            let ref = outgoing.reference!
            let changeKey = ref.changeKey.map { #" ChangeKey="\#(OWACreateCalendarEventPayload.escapeXML($0))""# } ?? ""
            itemXML = """
            <t:\(element)>\(subjectXML)\(recipients)<t:ReferenceItemId Id="\(OWACreateCalendarEventPayload.escapeXML(ref.id))"\(changeKey)/>\
            <t:NewBodyContent BodyType="\(outgoing.bodyFormat.rawValue)"><![CDATA[\(html)]]></t:NewBodyContent></t:\(element)>
            """
        }

        return soapEnvelope("""
            <m:CreateItem MessageDisposition="\(disposition)">
              <m:SavedItemFolderId><t:DistinguishedFolderId Id="\(savedFolder)"/></m:SavedItemFolderId>
              <m:Items>\(itemXML)</m:Items>
            </m:CreateItem>
        """)
    }

    /// Pictures pasted into the text, attached to a saved draft as inline files its body refers
    /// to by `cid:`. A reply or a forward cannot carry attachments in `CreateItem` itself.
    /// Stands for a file's base64 in a request body until the bytes are put in as they are:
    /// escaping 48 MB of base64 character by character (`OWAClient.serializeJSONTypeFirst`)
    /// would take seconds and several copies. Base64 needs no escaping in JSON or XML.
    static let attachmentContentMarker = "OWAWIDGET-ATTACHMENT-CONTENT-7c1e4b"

    /// A name or a type without the marker: the bytes go where the marker first stands, and a
    /// file named after it would get them in its name.
    static func withoutContentMarker(_ text: String) -> String {
        text.replacingOccurrences(of: attachmentContentMarker, with: "_", options: .caseInsensitive)
    }

    /// One attached file (not inline), its content left as `attachmentContentMarker`.
    static func createFileAttachmentJSON(parent ref: MailItemRef, file: MailOutgoingFile, timeZoneID: String) -> [String: Any] {
        [
            "__type": "CreateAttachmentJsonRequest:#Exchange",
            "Header": header(version: sendingVersion, timeZoneID: timeZoneID),
            "Body": [
                "__type": "CreateAttachmentRequest:#Exchange",
                "ParentItemId": itemID(ref),
                "Attachments": [[
                    "__type": "FileAttachment:#Exchange",
                    "Name": withoutContentMarker(file.name),
                    "ContentType": withoutContentMarker(file.contentType),
                    "IsInline": false,
                    "Content": attachmentContentMarker,
                ] as [String: Any]],
            ] as [String: Any],
        ]
    }

    static func createFileAttachmentSOAP(parent ref: MailItemRef, file: MailOutgoingFile) -> String {
        let escape = OWACreateCalendarEventPayload.escapeXML
        return soapEnvelope("""
            <m:CreateAttachment>
              <m:ParentItemId Id="\(escape(ref.id))"\(ref.changeKey.map { " ChangeKey=\"" + escape($0) + "\"" } ?? "")/>
              <m:Attachments><t:FileAttachment><t:Name>\(escape(withoutContentMarker(file.name)))</t:Name><t:ContentType>\(escape(withoutContentMarker(file.contentType)))</t:ContentType><t:IsInline>false</t:IsInline><t:Content>\(attachmentContentMarker)</t:Content></t:FileAttachment></m:Attachments>
            </m:CreateAttachment>
        """)
    }

    /// Takes attachments off a draft (a forward's copies of the original's files).
    static func deleteAttachmentsJSON(_ ids: [String], timeZoneID: String) -> [String: Any] {
        [
            "__type": "DeleteAttachmentJsonRequest:#Exchange",
            "Header": header(version: sendingVersion, timeZoneID: timeZoneID),
            "Body": [
                "__type": "DeleteAttachmentRequest:#Exchange",
                "AttachmentIds": ids.map { ["__type": "AttachmentId:#Exchange", "Id": $0] },
            ] as [String: Any],
        ]
    }

    static func deleteAttachmentsSOAP(_ ids: [String]) -> String {
        let items = ids.map { #"<t:AttachmentId Id="\#(OWACreateCalendarEventPayload.escapeXML($0))"/>"# }.joined()
        return soapEnvelope("""
            <m:DeleteAttachment>
              <m:AttachmentIds>\(items)</m:AttachmentIds>
            </m:DeleteAttachment>
        """)
    }

    /// The draft's attachments that stand for the ones the user removed: by name and size, in
    /// order. When the server changed the size, by name alone, but only if every file of that name
    /// was removed. `nil` when one is not found or cannot be told from a file the user kept.
    static func matchingAttachments(_ removed: [MailAttachmentInfo], in draft: [MailAttachmentInfo]) -> [String]? {
        var pool = draft.filter { !$0.isInline }
        var ids: [String] = []
        var unmatched: [String: Int] = [:]
        for original in removed {
            if let index = pool.firstIndex(where: { $0.name == original.name && $0.size == original.size }) {
                ids.append(pool.remove(at: index).id)
            } else {
                unmatched[original.name, default: 0] += 1
            }
        }
        for (name, count) in unmatched {
            let sameName = pool.filter { $0.name == name }
            guard sameName.count == count else { return nil }
            ids += sameName.map(\.id)
        }
        return ids
    }

    static func createInlineAttachmentsSOAP(parent ref: MailItemRef, images: [MailInlineImage]) -> String {
        let files = images.map { image in
            "<t:FileAttachment><t:Name>\(OWACreateCalendarEventPayload.escapeXML(image.name))</t:Name>"
                + "<t:ContentType>\(OWACreateCalendarEventPayload.escapeXML(image.contentType))</t:ContentType>"
                + "<t:ContentId>\(OWACreateCalendarEventPayload.escapeXML(image.contentID))</t:ContentId>"
                + "<t:IsInline>true</t:IsInline>"
                + "<t:Content>\(image.data.base64EncodedString())</t:Content></t:FileAttachment>"
        }.joined()
        return soapEnvelope("""
            <m:CreateAttachment>
              <m:ParentItemId Id="\(OWACreateCalendarEventPayload.escapeXML(ref.id))"\(ref.changeKey.map { " ChangeKey=\"" + OWACreateCalendarEventPayload.escapeXML($0) + "\"" } ?? "")/>
              <m:Attachments>\(files)</m:Attachments>
            </m:CreateAttachment>
        """)
    }

    /// Sends a draft as it is on the server, a copy to Sent Items.
    static func sendItemSOAP(_ ref: MailItemRef) -> String {
        soapEnvelope("""
            <m:SendItem SaveItemToFolder="true">
              <m:ItemIds>\(itemIDXML(ref))</m:ItemIds>
              <m:SavedItemFolderId><t:DistinguishedFolderId Id="sentitems"/></m:SavedItemFolderId>
            </m:SendItem>
        """)
    }

    /// Removes a draft this app created for review and the user did not send.
    static func deleteItemSOAP(_ ref: MailItemRef) -> String {
        soapEnvelope("""
            <m:DeleteItem DeleteType="HardDelete">
              <m:ItemIds>\(itemIDXML(ref))</m:ItemIds>
            </m:DeleteItem>
        """)
    }

    private static func itemIDXML(_ ref: MailItemRef) -> String {
        let changeKey = ref.changeKey.map { " ChangeKey=\"" + OWACreateCalendarEventPayload.escapeXML($0) + "\"" } ?? ""
        return "<t:ItemId Id=\"" + OWACreateCalendarEventPayload.escapeXML(ref.id) + "\"" + changeKey + "/>"
    }

    // MARK: - Sending (OWA JSON)
    //
    // The same operations through `service.svc`, for a server that publishes OWA without EWS
    // (`OWAClient.preferringEWS`). OWA's JSON is the EWS schema with `__type` names, so each
    // body mirrors its SOAP twin above. `CreateItem` of a new message is what OWA itself sent
    // in a HAR of 2026-12-09 (`CreateMessageForComposeSend`); the rest follows the schema.

    static let sendingVersion = "V2015_10_15"

    private static func recipientsJSON(_ addresses: [String]) -> [[String: Any]] {
        addresses.map { ["EmailAddress": $0, "RoutingType": "SMTP", "MailboxType": "Mailbox"] }
    }

    private static func exchangeBody(_ outgoing: MailOutgoing) -> [String: Any] {
        ["__type": "BodyContentType:#Exchange", "BodyType": outgoing.bodyFormat.rawValue, "Value": messageBody(outgoing)]
    }

    /// `CreateItem` for a new message, a reply, a reply-all or a forward, as `createMessageSOAP`.
    /// Sent mail goes to Sent Items and a saved one to Drafts by default, as in OWA's own request.
    static func createMessageJSON(_ outgoing: MailOutgoing, timeZoneID: String) -> [String: Any] {
        let subject = outgoing.subject.trimmingCharacters(in: .whitespacesAndNewlines)
        var item: [String: Any]
        if outgoing.kind == .new || outgoing.reference == nil {
            item = [
                "__type": "Message:#Exchange",
                "Body": exchangeBody(outgoing),
                "Importance": "Normal",
                "Sensitivity": "Normal",
                "IsDeliveryReceiptRequested": false,
                "IsReadReceiptRequested": false,
            ]
        } else {
            let type: String = switch outgoing.kind {
            case .reply: "ReplyToItem"
            case .replyAll: "ReplyAllToItem"
            case .forward, .new: "ForwardItem"
            }
            item = [
                "__type": "\(type):#Exchange",
                "ReferenceItemId": itemID(outgoing.reference!),
                "NewBodyContent": exchangeBody(outgoing),
            ]
        }
        // An empty subject keeps the server's RE:/FW:, no recipients keep a reply's own.
        if !subject.isEmpty { item["Subject"] = subject }
        if !outgoing.to.isEmpty { item["ToRecipients"] = recipientsJSON(outgoing.to) }
        if !outgoing.cc.isEmpty { item["CcRecipients"] = recipientsJSON(outgoing.cc) }

        var body: [String: Any] = [
            "__type": "CreateItemRequest:#Exchange",
            "Items": [item],
            "ClientSupportsIrm": true,
            "OutboundCharset": "AlwaysUTF8",
            "PromoteEmojiContentToInlineAttachmentsCount": 0,
            "UnpromotedInlineImageCount": 0,
            "MessageDisposition": outgoing.send ? "SendAndSaveCopy" : "SaveOnly",
        ]
        if item["__type"] as? String == "Message:#Exchange" { body["ComposeOperation"] = "newMail" }
        return [
            "__type": "CreateItemJsonRequest:#Exchange",
            "Header": header(version: sendingVersion, timeZoneID: timeZoneID),
            "Body": body,
        ]
    }

    /// Pictures pasted into the text, attached to a saved draft, as `createInlineAttachmentsSOAP`.
    static func createInlineAttachmentsJSON(parent ref: MailItemRef, images: [MailInlineImage], timeZoneID: String) -> [String: Any] {
        [
            "__type": "CreateAttachmentJsonRequest:#Exchange",
            "Header": header(version: sendingVersion, timeZoneID: timeZoneID),
            "Body": [
                "__type": "CreateAttachmentRequest:#Exchange",
                "ParentItemId": itemID(ref),
                "Attachments": images.map { image in [
                    "__type": "FileAttachment:#Exchange",
                    "Name": image.name,
                    "ContentType": image.contentType,
                    "ContentId": image.contentID,
                    "IsInline": true,
                    "Content": image.data.base64EncodedString(),
                ] as [String: Any] },
            ] as [String: Any],
        ]
    }

    /// `ComposeOperation` as OWA names it when it sends a draft.
    static func composeOperation(_ kind: MailOutgoing.Kind) -> String {
        switch kind {
        case .new: "newMail"
        case .reply: "reply"
        case .replyAll: "replyAll"
        case .forward: "forward"
        }
    }

    /// Sends a draft as it is on the server, a copy to Sent Items, as OWA sends one
    /// (`UpdateMessageForComposeSend`, HARs of a reply-all and a forward on 2026-12-09):
    /// `UpdateItem` with `SendAndSaveCopy` and what the draft was written as. OWA rewrites every
    /// field there; an update needs only one change, and this one sets what the app never asks
    /// for anyway: no read receipt.
    static func sendDraftJSON(_ ref: MailItemRef, kind: MailOutgoing.Kind?, timeZoneID: String) -> [String: Any] {
        var body: [String: Any] = [
            "__type": "UpdateItemRequest:#Exchange",
            "ItemChanges": [[
                "__type": "ItemChange:#Exchange",
                "Updates": [[
                    "__type": "SetItemField:#Exchange",
                    "Path": propertyURI("IsReadReceiptRequested"),
                    "Item": ["__type": "Message:#Exchange", "IsReadReceiptRequested": false],
                ]],
                "ItemId": itemID(ref),
            ] as [String: Any]],
            "ConflictResolution": "AlwaysOverwrite",
            "ClientSupportsIrm": true,
            "SendCalendarInvitationsOrCancellations": "SendToNone",
            "MessageDisposition": "SendAndSaveCopy",
            "SuppressReadReceipts": false,
            "OutboundCharset": "AlwaysUTF8",
            "PromoteEmojiContentToInlineAttachmentsCount": 0,
            "UnpromotedInlineImageCount": 0,
            "PromoteInlineAttachments": false,
            "SendOnNotFoundError": true,
        ]
        if let kind { body["ComposeOperation"] = composeOperation(kind) }
        return [
            "__type": "UpdateItemJsonRequest:#Exchange",
            "Header": header(version: "Exchange2015", timeZoneID: timeZoneID),
            "Body": body,
        ]
    }

    /// Removes a draft this app created for review and the user did not send.
    static func deleteDraftJSON(_ ref: MailItemRef, timeZoneID: String) -> [String: Any] {
        [
            "__type": "DeleteItemJsonRequest:#Exchange",
            "Header": header(version: sendingVersion, timeZoneID: timeZoneID),
            "Body": [
                "__type": "DeleteItemRequest:#Exchange",
                "ItemIds": [itemID(ref)],
                "DeleteType": "HardDelete",
                "SendMeetingCancellations": "SendToNone",
                "AffectedTaskOccurrences": "AllOccurrences",
                "SuppressReadReceipts": true,
            ] as [String: Any],
        ]
    }

    private static func soapEnvelope(_ body: String) -> String {
        """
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
