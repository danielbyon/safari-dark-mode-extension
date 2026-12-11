import Foundation

/// Applies the same Unicode name rules in the store and browser resolver.
///
/// Names trim Unicode whitespace, normalize to NFC, and allow at most 64 extended grapheme clusters.
/// Uniqueness uses the shared Unicode 16 full case-fold table followed by NFC. Copy suffixes, including
/// their number, count toward the same limit; only the source prefix is shortened at grapheme boundaries.
package enum ThemeName {
    package static let maximumGraphemeCount = 64
    private static let unicodeVersion = "16.0.0"

    private struct CaseFoldData: Decodable {
        let unicodeVersion: String
        let mappings: [String: String]
    }

    package struct DisplayName: Equatable {
        package let themeID: String
        package let value: String
    }

    private static let caseFoldMappings: [UInt32: String] = {
        guard let url = Bundle.module.url(forResource: "unicode-case-fold-16", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let table = try? JSONDecoder().decode(CaseFoldData.self, from: data),
              table.unicodeVersion == unicodeVersion else {
            preconditionFailure("The bundled Unicode case-fold table is missing or has the wrong version")
        }
        return Dictionary(uniqueKeysWithValues: table.mappings.compactMap { key, value in
            UInt32(key, radix: 16).map { ($0, value) }
        })
    }()

    package static func normalized(_ input: String) -> String? {
        let trimmed = trimUnicodeWhitespace(input).precomposedStringWithCanonicalMapping
        guard !trimmed.isEmpty,
              !trimmed.unicodeScalars.contains(where: isControl),
              trimmed.count <= maximumGraphemeCount else {
            return nil
        }
        return trimmed
    }

    package static func comparisonKey(_ input: String) -> String {
        let value = normalized(input) ?? input.precomposedStringWithCanonicalMapping
        let folded = value.unicodeScalars.map { caseFoldMappings[$0.value] ?? String($0) }.joined()
        return folded.precomposedStringWithCanonicalMapping
    }

    package static func legacyDisplayName(for themeID: String) -> String {
        let safeScalars = themeID.unicodeScalars.map { scalar in
            isControl(scalar) ? Unicode.Scalar(0x20)! : scalar
        }
        let readable = trimUnicodeWhitespace(String(String.UnicodeScalarView(safeScalars)))
        let bounded = String(readable.prefix(maximumGraphemeCount))
        return normalized(bounded) ?? "Custom Theme"
    }

    package static func copyName(from sourceName: String, occupiedNames: [String]) -> String {
        let source = normalized(sourceName) ?? "Custom Theme"
        var occupied = Set(occupiedNames.map(comparisonKey))
        var suffixNumber = 1
        while true {
            let suffix = suffixNumber == 1 ? " Copy" : " Copy \(suffixNumber)"
            let prefixLength = max(0, maximumGraphemeCount - suffix.count)
            let prefix = trimUnicodeWhitespace(String(source.prefix(prefixLength)))
            let candidate = normalized(prefix + suffix) ?? suffix.trimmingCharacters(in: .whitespaces)
            let key = comparisonKey(candidate)
            if occupied.insert(key).inserted {
                return candidate
            }
            suffixNumber += 1
        }
    }

    package static func effectiveDisplayNames(_ records: [(id: String, requestedName: String)]) -> [DisplayName] {
        let sorted = records.map { record in
            (id: record.id, requestedName: normalized(record.requestedName) ?? legacyDisplayName(for: record.id))
        }.sorted { Array($0.id.utf8).lexicographicallyPrecedes(Array($1.id.utf8)) }

        var groups: [String: [(id: String, requestedName: String)]] = [:]
        for record in sorted {
            groups[comparisonKey(record.requestedName), default: []].append(record)
        }
        let winnerIDs = Set(groups.values.compactMap { $0.first.map { Data($0.id.utf8) } })
        var occupiedNames = Set(sorted.map { comparisonKey($0.requestedName) })
        var displayNames: [Data: String] = [:]
        for record in sorted where winnerIDs.contains(Data(record.id.utf8)) {
            displayNames[Data(record.id.utf8)] = record.requestedName
        }

        for record in sorted where !winnerIDs.contains(Data(record.id.utf8)) {
            let name = copyName(from: record.requestedName, occupiedNames: Array(occupiedNames))
            displayNames[Data(record.id.utf8)] = name
            occupiedNames.insert(comparisonKey(name))
        }

        return sorted.compactMap { record in
            displayNames[Data(record.id.utf8)].map { DisplayName(themeID: record.id, value: $0) }
        }
    }

    private static func isControl(_ scalar: Unicode.Scalar) -> Bool {
        (0x00 ... 0x1F).contains(scalar.value) || (0x7F ... 0x9F).contains(scalar.value)
    }

    private static func trimUnicodeWhitespace(_ value: String) -> String {
        let scalars = Array(value.unicodeScalars)
        var start = 0
        var end = scalars.count
        while start < end, isWhitespace(scalars[start].value) { start += 1 }
        while end > start, isWhitespace(scalars[end - 1].value) { end -= 1 }
        return String(String.UnicodeScalarView(scalars[start ..< end]))
    }

    private static func isWhitespace(_ value: UInt32) -> Bool {
        (0x0009 ... 0x000D).contains(value) || value == 0x0020 || value == 0x0085 || value == 0x00A0 ||
            value == 0x1680 || (0x2000 ... 0x200A).contains(value) || value == 0x2028 || value == 0x2029 ||
            value == 0x202F || value == 0x205F || value == 0x3000
    }
}
