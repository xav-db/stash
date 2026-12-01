import Foundation

/// A whitespace-tokenised search: every term must appear somewhere in the haystack,
/// case- and diacritic-insensitively. An empty query matches everything.
///
/// ```swift
/// let query = SearchQuery("zoom STAND")
/// assert(query.matches("Standup zoom link"))
/// assert(!query.matches("zoom"))
/// ```
public struct SearchQuery: Sendable {
    public let terms: [String]

    public init(_ raw: String) {
        terms = raw.split(whereSeparator: \.isWhitespace).map(String.init)
    }

    public func matches(_ haystacks: String...) -> Bool {
        matches(haystacks)
    }

    public func matches(_ haystacks: [String]) -> Bool {
        terms.allSatisfy { term in
            haystacks.contains { $0.range(of: term, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
        }
    }
}
