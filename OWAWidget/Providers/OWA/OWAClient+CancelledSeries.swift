import Foundation

/// A whole cancelled series, removed through its master (`RecurringMasterItemId` around an
/// occurrence id, as `OWARespondToCalendarEventPayload` answers a series).
///
/// Deleting occurrence by occurrence would leave those outside the loaded window, and they would
/// come back a week later. The loaded window does not prove the whole series is cancelled, so
/// the master's own `IsCancelled` is read first.
enum OWACancelledSeriesPayload {
    static func masterID(occurrenceID: String) -> [String: Any] {
        ["__type": "RecurringMasterItemId:#Exchange", "OccurrenceId": occurrenceID]
    }

    static func getMasterJSON(occurrenceID: String, timeZoneID: String) -> [String: Any] {
        [
            "__type": "GetItemJsonRequest:#Exchange",
            "Header": OWAMailPayloads.header(version: "Exchange2013", timeZoneID: timeZoneID),
            "Body": [
                "__type": "GetItemRequest:#Exchange",
                "ItemShape": [
                    "__type": "ItemResponseShape:#Exchange",
                    "BaseShape": "IdOnly",
                    "AdditionalProperties": [
                        ["__type": "PropertyUri:#Exchange", "FieldURI": "IsCancelled"] as [String: Any],
                    ],
                ] as [String: Any],
                "ItemIds": [masterID(occurrenceID: occurrenceID)],
            ] as [String: Any],
        ]
    }

    static func getMasterSOAP(occurrenceID: String) -> String {
        let id = OWACreateCalendarEventPayload.escapeXML(occurrenceID)
        return """
        <m:GetItem>
          <m:ItemShape>
            <t:BaseShape>IdOnly</t:BaseShape>
            <t:AdditionalProperties><t:FieldURI FieldURI="calendar:IsCancelled"/></t:AdditionalProperties>
          </m:ItemShape>
          <m:ItemIds><t:RecurringMasterItemId OccurrenceId="\(id)"/></m:ItemIds>
        </m:GetItem>
        """
    }

    /// Moved to "Deleted Items", nobody told: the same as deleting one cancelled meeting.
    static func deleteMasterJSON(occurrenceID: String, timeZoneID: String) -> [String: Any] {
        [
            "__type": "DeleteItemJsonRequest:#Exchange",
            "Header": OWAMailPayloads.header(version: OWAMailPayloads.sendingVersion, timeZoneID: timeZoneID),
            "Body": [
                "__type": "DeleteItemRequest:#Exchange",
                "ItemIds": [masterID(occurrenceID: occurrenceID)],
                "DeleteType": "MoveToDeletedItems",
                "SendMeetingCancellations": "SendToNone",
                "AffectedTaskOccurrences": "AllOccurrences",
                "SuppressReadReceipts": true,
            ] as [String: Any],
        ]
    }

    static func deleteMasterSOAP(occurrenceID: String) -> String {
        let id = OWACreateCalendarEventPayload.escapeXML(occurrenceID)
        return """
        <m:DeleteItem DeleteType="MoveToDeletedItems" SendMeetingCancellations="SendToNone" AffectedTaskOccurrences="AllOccurrences">
          <m:ItemIds><t:RecurringMasterItemId OccurrenceId="\(id)"/></m:ItemIds>
        </m:DeleteItem>
        """
    }

    /// `IsCancelled` of the first item in a JSON answer; `nil` when it is not there.
    static func isCancelled(json: Any) -> Bool? {
        if let object = json as? [String: Any] {
            if let flag = object["IsCancelled"] as? Bool { return flag }
            for value in object.values { if let flag = isCancelled(json: value) { return flag } }
        } else if let array = json as? [Any] {
            for value in array { if let flag = isCancelled(json: value) { return flag } }
        }
        return nil
    }

    static func isCancelled(soap: String) -> Bool? {
        guard let range = soap.range(of: #"<t:IsCancelled>\s*(true|false)\s*</t:IsCancelled>"#, options: .regularExpression) else {
            return nil
        }
        return soap[range].contains("true")
    }
}

extension OWAClient {
    /// Whether the series the occurrence belongs to is cancelled as a whole, by its master.
    func isSeriesCancelled(occurrenceID: String) async throws -> Bool {
        try await preferringOWA("Meeting series", readOnly: true) {
            let json = try await owaChangeCall(
                action: "GetItem",
                payload: OWACancelledSeriesPayload.getMasterJSON(occurrenceID: occurrenceID, timeZoneID: windowsTimezoneID()),
                mayRepeat: true, note: "series master", area: "Meeting"
            )
            return OWACancelledSeriesPayload.isCancelled(json: json) ?? false
        } ews: {
            let body = try await ewsCall(
                action: "GetItem", soap: OWACancelledSeriesPayload.getMasterSOAP(occurrenceID: occurrenceID),
                mayRepeat: true, note: "series master", area: "Meeting"
            )
            return OWACancelledSeriesPayload.isCancelled(soap: body) ?? false
        }
    }

    /// Deletes the whole series silently. A repeat after a dropped connection can only fail.
    func deleteSeries(occurrenceID: String) async throws {
        try await preferringOWA("Meeting series delete") {
            _ = try await owaChangeCall(
                action: "DeleteItem",
                payload: OWACancelledSeriesPayload.deleteMasterJSON(occurrenceID: occurrenceID, timeZoneID: windowsTimezoneID()),
                mayRepeat: true, note: "cancelled series", area: "Meeting"
            )
        } ews: {
            _ = try await ewsCall(
                action: "DeleteItem", soap: OWACancelledSeriesPayload.deleteMasterSOAP(occurrenceID: occurrenceID),
                mayRepeat: true, note: "cancelled series", area: "Meeting"
            )
        }
    }
}
