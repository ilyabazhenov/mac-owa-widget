import Foundation

enum PaletteAction: Hashable {
    case calendar, sync, createMeeting, inbox, compose
    case event(String), contact(String), searchMailbox(String)
    case conversation(String, folder: MailFolderRef)
    case message(String, folder: MailFolderRef)
}

struct PaletteRow: Identifiable, Equatable {
    let action: PaletteAction
    let icon: String
    let title: String
    var detail = ""
    var keywords = ""
    var id: PaletteAction { action }
}

/// Pure local search. Only an explicit @ prefix opts in to a directory lookup.
struct PaletteSearch: Equatable {
    let text: String
    let peopleOnly: Bool
    private let terms: [String]

    init(_ raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        peopleOnly = trimmed.hasPrefix("@")
        text = String(trimmed.dropFirst(peopleOnly ? 1 : 0)).trimmingCharacters(in: .whitespacesAndNewlines)
        terms = Self.normalize(text).split(whereSeparator: \.isWhitespace).map(String.init)
    }

    var directoryQuery: String? { peopleOnly && text.count >= 2 ? text : nil }

    private static func normalize(_ value: String) -> String {
        value.lowercased().replacingOccurrences(of: "ё", with: "е")
            .folding(options: [.diacriticInsensitive, .widthInsensitive], locale: nil)
    }

    func results(commands: [PaletteRow], events: [PaletteRow], people: [PaletteRow], mail: [PaletteRow],
                 searchMailboxTitle: String?, presenting: Bool) -> [PaletteRow] {
        guard !presenting else { return [] }
        var seen = Set<PaletteAction>()
        func hits(_ rows: [PaletteRow], limit: Int) -> [PaletteRow] {
            var result: [PaletteRow] = []
            for row in rows {
                if !terms.isEmpty {
                    let haystack = Self.normalize([row.title, row.detail, row.keywords].joined(separator: " "))
                    guard terms.allSatisfy({ haystack.contains($0) }) else { continue }
                }
                guard seen.insert(row.id).inserted else { continue }
                result.append(row)
                if result.count == limit { break }
            }
            return result
        }
        if peopleOnly { return hits(people, limit: 12) }
        var result = hits(commands, limit: 6)
        result += hits(events, limit: text.isEmpty ? 3 : 5)
        if !text.isEmpty {
            result += hits(people, limit: 4)
            result += hits(mail, limit: 4)
            if let searchMailboxTitle {
                result.append(PaletteRow(action: .searchMailbox(text), icon: "magnifyingglass",
                                         title: searchMailboxTitle, detail: text))
            }
        }
        return result
    }

    static func moved(from id: PaletteAction?, by step: Int, in rows: [PaletteRow]) -> PaletteAction? {
        guard !rows.isEmpty else { return nil }
        let index = rows.firstIndex { $0.id == id } ?? 0
        return rows[(index + (step % rows.count) + rows.count) % rows.count].id
    }
}
