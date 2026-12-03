import Foundation

/// Narrows a folder listing to names containing every word of `query`,
/// ignoring case and accents ("cafe" finds "Café"). Keeps the given order.
public func filterItems(_ items: [FileItem], matching query: String) -> [FileItem] {
    let words = query.split(whereSeparator: \.isWhitespace).map(String.init)
    guard !words.isEmpty else { return items }
    let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
    return items.filter { item in
        words.allSatisfy { item.name.range(of: $0, options: options) != nil }
    }
}
