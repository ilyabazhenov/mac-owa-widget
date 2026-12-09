import Foundation

/// The address book beyond search: someone's place in the organization chart.
extension OWAClient {
    /// One `GetOrganizationHierarchyForPersona` request: manager, the chain above, peers and
    /// direct reports with their titles. `nil` when the address is not in the address book.
    func organizationHierarchy(email: String) async throws -> OrgHierarchy? {
        let data = try await mailServiceCall(
            action: "GetOrganizationHierarchyForPersona",
            payload: OWAOrgHierarchyPayload.make(email: email)
        )
        return OWAOrgHierarchyParser.hierarchy(fromJSONData: data)
    }

    /// One `ResolveNames` request: title, department, office, city and manager, OWA JSON first.
    /// `nil` when the address book has nobody with this address.
    func personProfile(email: String) async throws -> PersonProfile? {
        try await preferringOWA("ResolveNames", readOnly: true) {
            let data = try await mailServiceCall(
                action: "ResolveNames", payload: OWAResolveNamesPayload.json(email: email, timeZoneID: windowsTimezoneID())
            )
            guard let json = try? JSONSerialization.jsonObject(with: data) else { throw OWAError.invalidResponse }
            if let code = OWAMailParsers.errorCode(in: json), !OWAResolveNamesPayload.acceptedCodes.contains(code) {
                throw OWAError.ewsError(code)
            }
            return try OWAResolveNamesParser.profile(fromJSON: json, email: email)
        } ews: {
            let body = try await ewsCall(
                action: "ResolveNames",
                soap: OWAResolveNamesPayload.soap(email: email),
                mayRepeat: true,
                note: "",
                area: "People",
                acceptedCodes: OWAResolveNamesPayload.acceptedCodes
            )
            return OWAResolveNamesParser.profile(fromXML: body, email: email)
        }
    }
}
