import Foundation

/// `ResolveNames` (OWA JSON first, EWS SOAP after any failure) with the full contact from the address book: title, department, office,
/// city and the manager. Shape checked on Exchange 2019 (2026-11-21).
enum OWAResolveNamesPayload {
    /// `ContactDataShape="AllProperties"` (Exchange2010_SP2+) is what brings `ManagerMailbox` and
    /// `DirectReports`. `ActiveDirectory` only: the user's own contacts are not the org chart.
    static func soap(email: String) -> String {
        """
        <?xml version="1.0" encoding="utf-8"?>
        <soap:Envelope xmlns:soap="http://schemas.xmlsoap.org/soap/envelope/" \
        xmlns:t="http://schemas.microsoft.com/exchange/services/2006/types" \
        xmlns:m="http://schemas.microsoft.com/exchange/services/2006/messages">
          <soap:Header>
            <t:RequestServerVersion Version="Exchange2013_SP1"/>
          </soap:Header>
          <soap:Body>
            <m:ResolveNames ReturnFullContactData="true" SearchScope="ActiveDirectory" ContactDataShape="AllProperties">
              <m:UnresolvedEntry>\(OWACreateCalendarEventPayload.escapeXML(email))</m:UnresolvedEntry>
            </m:ResolveNames>
          </soap:Body>
        </soap:Envelope>
        """
    }

    /// The same through OWA JSON: the EWS attributes become fields.
    static func json(email: String, timeZoneID: String) -> [String: Any] {
        [
            "__type": "ResolveNamesJsonRequest:#Exchange",
            "Header": OWAMailPayloads.header(version: "Exchange2013", timeZoneID: timeZoneID),
            "Body": [
                "__type": "ResolveNamesRequest:#Exchange",
                "UnresolvedEntry": email,
                "ReturnFullContactData": true,
                "SearchScope": "ActiveDirectory",
                "ContactDataShape": "AllProperties",
            ] as [String: Any],
        ]
    }

    /// Answers, not failures: nobody by that address, or several candidates.
    static let acceptedCodes: Set<String> = ["ErrorNameResolutionNoResults", "ErrorNameResolutionMultipleResults"]
}

enum OWAResolveNamesParser {
    /// The entry for `email`, or `nil` when the address book has nobody with that address.
    /// Several candidates (a partial match) count as nobody unless one has exactly that address.
    static func profile(fromXML xml: String, email: String) -> PersonProfile? {
        let wanted = email.lowercased()
        return resolutions(fromXML: xml)
            .first { $0.email.lowercased() == wanted || $0.aliases.contains(wanted) }?
            .profile
    }

    /// `profile(fromXML:email:)` from OWA JSON. `nil` for nobody; `invalidResponse` when the
    /// answer has no resolutions at all and is no "nobody" either, a shape this parser does not
    /// know.
    static func profile(fromJSON json: Any, email: String) throws -> PersonProfile? {
        let code = OWAMailParsers.errorCode(in: json)
        if code == "ErrorNameResolutionNoResults" { return nil }
        guard let set = resolutionSet(in: json) else { throw OWAError.invalidResponse }
        let wanted = email.lowercased()
        return resolutions(fromJSONSet: set)
            .first { $0.email.lowercased() == wanted || $0.aliases.contains(wanted) }?
            .profile
    }

    private static func resolutionSet(in value: Any) -> [String: Any]? {
        if let object = value as? [String: Any] {
            if let set = object["ResolutionSet"] as? [String: Any] { return set }
            for child in object.values { if let found = resolutionSet(in: child) { return found } }
        } else if let array = value as? [Any] {
            for child in array { if let found = resolutionSet(in: child) { return found } }
        }
        return nil
    }

    static func resolutions(fromJSONSet set: [String: Any]) -> [Resolution] {
        func text(_ value: Any?) -> String? {
            guard let string = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !string.isEmpty else { return nil }
            return string
        }
        // A dictionary of EWS (addresses, emails) as JSON: an array of entries with `Key`, or
        // an object by key.
        func entries(_ value: Any?) -> [(key: String?, value: [String: Any])] {
            if let array = value as? [[String: Any]] { return array.map { ($0["Key"] as? String, $0) } }
            if let object = value as? [String: Any] {
                return object.compactMap { key, entry in (entry as? [String: Any]).map { (key, $0) } }
            }
            return []
        }
        let list = set["Resolutions"] as? [[String: Any]] ?? set["Resolution"] as? [[String: Any]] ?? []
        return list.compactMap { resolution -> Resolution? in
            let mailbox = resolution["Mailbox"] as? [String: Any] ?? [:]
            let contact = resolution["Contact"] as? [String: Any] ?? [:]
            guard let email = text(mailbox["EmailAddress"]) else { return nil }
            var aliases = Set<String>()
            for case let value as String in (contact["EmailAddresses"] as? [Any] ?? []).compactMap({ ($0 as? [String: Any])?["Value"] ?? $0 }) {
                let lower = value.lowercased()
                aliases.insert(lower.hasPrefix("smtp:") ? String(lower.dropFirst(5)) : lower)
            }
            let city = entries(contact["PhysicalAddresses"]).first { $0.key == "Business" }.flatMap { text($0.value["City"]) }
            let managerBox = (contact["ManagerMailbox"] as? [String: Any]).map { $0["Mailbox"] as? [String: Any] ?? $0 }
            let manager = managerBox.flatMap { box -> OrgPerson? in
                guard let address = text(box["EmailAddress"]) else { return nil }
                return OrgPerson(name: text(box["Name"]) ?? address, email: address, title: nil)
            }
            let reports = contact["DirectReports"]
            let directReports = (reports as? [Any])?.count
                ?? ((reports as? [String: Any])?["Mailbox"] as? [Any])?.count
                ?? 0
            let profile = PersonProfile(
                name: text(contact["DisplayName"]) ?? text(mailbox["Name"]) ?? email,
                email: email,
                isDistributionList: text(mailbox["MailboxType"]).map { $0.hasSuffix("DL") } ?? false,
                title: text(contact["JobTitle"]),
                department: text(contact["Department"]),
                office: text(contact["OfficeLocation"]),
                city: city,
                company: text(contact["CompanyName"]),
                manager: manager,
                directReportsCount: directReports
            )
            return Resolution(profile: profile, aliases: aliases)
        }
    }

    struct Resolution {
        var profile: PersonProfile
        var email: String { profile.email }
        /// Lowercased SMTP addresses from `EmailAddresses` (`smtp:` prefixes dropped).
        var aliases: Set<String>
    }

    static func resolutions(fromXML xml: String) -> [Resolution] {
        let collector = Collector()
        let parser = XMLParser(data: Data(xml.utf8))
        parser.shouldProcessNamespaces = true
        parser.delegate = collector
        guard parser.parse() else { return [] }
        return collector.results
    }

    private final class Collector: NSObject, XMLParserDelegate {
        var results: [Resolution] = []
        private var path: [String] = []
        private var text = ""
        private var entryKey: String?
        private var fields: [String: String] = [:]
        private var manager: (name: String?, email: String?) = (nil, nil)
        private var directReports = 0
        private var aliases = Set<String>()

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) {
            path.append(name)
            text = ""
            if name == "Resolution" {
                fields = [:]
                manager = (nil, nil)
                directReports = 0
                aliases = []
            }
            if name == "Entry" { entryKey = attributes["Key"] }
            if name == "Mailbox", path.dropLast().last == "DirectReports" { directReports += 1 }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            text += string
        }

        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            defer { path.removeLast(); text = "" }
            let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let at = path.lastIndex(of: "Resolution") else { return }
            let inner = Array(path[(at + 1)...])
            switch inner {
            case ["Mailbox", "Name"]: fields["mailboxName"] = value
            case ["Mailbox", "EmailAddress"]: fields["email"] = value
            case ["Mailbox", "MailboxType"]: fields["mailboxType"] = value
            case ["Contact", "DisplayName"]: fields["displayName"] = value
            case ["Contact", "JobTitle"]: fields["title"] = value
            case ["Contact", "Department"]: fields["department"] = value
            case ["Contact", "OfficeLocation"]: fields["office"] = value
            case ["Contact", "CompanyName"]: fields["company"] = value
            case ["Contact", "PhysicalAddresses", "Entry", "City"] where entryKey == "Business": fields["city"] = value
            case ["Contact", "EmailAddresses", "Entry"]:
                let lower = value.lowercased()
                if lower.hasPrefix("smtp:") { aliases.insert(String(lower.dropFirst(5))) }
            case ["Contact", "ManagerMailbox", "Mailbox", "Name"]: manager.name = value
            case ["Contact", "ManagerMailbox", "Mailbox", "EmailAddress"]: manager.email = value
            case []:
                finishResolution()
            default:
                break
            }
        }

        private func finishResolution() {
            func field(_ key: String) -> String? {
                guard let value = fields[key], !value.isEmpty else { return nil }
                return value
            }
            guard let email = field("email") else { return }
            let managerPerson = manager.email.flatMap { address -> OrgPerson? in
                guard !address.isEmpty else { return nil }
                let name = manager.name.flatMap { $0.isEmpty ? nil : $0 } ?? address
                return OrgPerson(name: name, email: address, title: nil)
            }
            let profile = PersonProfile(
                // The mailbox name is often the sign-in alias; the contact has the display name.
                name: field("displayName") ?? field("mailboxName") ?? email,
                email: email,
                isDistributionList: field("mailboxType").map { $0.hasSuffix("DL") } ?? false,
                title: field("title"),
                department: field("department"),
                office: field("office"),
                city: field("city"),
                company: field("company"),
                manager: managerPerson,
                directReportsCount: directReports
            )
            results.append(Resolution(profile: profile, aliases: aliases))
        }
    }
}
