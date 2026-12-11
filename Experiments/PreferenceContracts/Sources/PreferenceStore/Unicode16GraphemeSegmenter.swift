import Foundation

/// Segments names with the pinned Unicode 16.0 extended grapheme rules.
package enum Unicode16GraphemeSegmenter {
    private struct PropertyRange: Decodable {
        let start: UInt32
        let end: UInt32
        let value: String
    }

    private struct CodePointRange: Decodable {
        let start: UInt32
        let end: UInt32
    }

    private struct Table: Decodable {
        let unicodeVersion: String
        let graphemeBreakRanges: [PropertyRange]
        let extendedPictographicRanges: [CodePointRange]
        let indicConjunctBreakRanges: [PropertyRange]
    }

    private static let table: Table = {
        guard let url = Bundle.module.url(forResource: "unicode-grapheme-16", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let decodedTable = try? JSONDecoder().decode(Table.self, from: data),
              decodedTable.unicodeVersion == "16.0.0" else {
            preconditionFailure("The bundled Unicode grapheme table is missing or has the wrong version")
        }

        return decodedTable
    }()

    package static func clusters(in value: String) -> [String] {
        let scalars = Array(value.unicodeScalars)
        guard !scalars.isEmpty else {
            return []
        }

        var clusters: [String] = []
        var clusterStart = 0
        for boundary in 1 ... scalars.count where boundary == scalars.count || shouldBreak(at: boundary, in: scalars) {
            clusters.append(String(String.UnicodeScalarView(scalars[clusterStart ..< boundary])))
            clusterStart = boundary
        }
        return clusters
    }

    private static func shouldBreak(at boundary: Int, in scalars: [Unicode.Scalar]) -> Bool {
        let previous = graphemeBreak(for: scalars[boundary - 1])
        let current = graphemeBreak(for: scalars[boundary])

        if previous == "CR", current == "LF" {
            return false
        }
        if isControl(previous) || isControl(current) {
            return true
        }

        if continuesHangulCluster(after: previous, with: current) {
            return false
        }

        if ["Extend", "ZWJ"].contains(current) {
            return false
        }
        if current == "SpacingMark" {
            return false
        }
        if previous == "Prepend" {
            return false
        }
        if indicConjunctBreak(for: scalars[boundary]) == "Consonant",
           joinsIndicConjunct(before: boundary, in: scalars) {
            return false
        }
        if isExtendedPictographic(scalars[boundary].value), previous == "ZWJ",
           followsExtendedPictographic(before: boundary - 1, in: scalars) {
            return false
        }
        if previous == "Regional_Indicator", current == "Regional_Indicator",
           precedingRegionalIndicatorCount(before: boundary, in: scalars).isMultiple(of: 2) == false {
            return false
        }

        return true
    }

    private static func continuesHangulCluster(after previous: String, with current: String) -> Bool {
        if previous == "L", ["L", "V", "LV", "LVT"].contains(current) {
            return true
        }
        if ["LV", "V"].contains(previous), ["V", "T"].contains(current) {
            return true
        }
        return ["LVT", "T"].contains(previous) && current == "T"
    }

    private static func isControl(_ value: String) -> Bool {
        ["Control", "CR", "LF"].contains(value)
    }

    private static func joinsIndicConjunct(before boundary: Int, in scalars: [Unicode.Scalar]) -> Bool {
        var cursor = boundary - 1
        var hasLinker = false
        while cursor >= 0 {
            switch indicConjunctBreak(for: scalars[cursor]) {
            case "Extend":
                cursor -= 1
            case "Linker":
                hasLinker = true
                cursor -= 1
            case "Consonant":
                return hasLinker
            default:
                return false
            }
        }
        return false
    }

    private static func followsExtendedPictographic(before boundary: Int, in scalars: [Unicode.Scalar]) -> Bool {
        var cursor = boundary - 1
        while cursor >= 0, graphemeBreak(for: scalars[cursor]) == "Extend" {
            cursor -= 1
        }
        return cursor >= 0 && isExtendedPictographic(scalars[cursor].value)
    }

    private static func precedingRegionalIndicatorCount(before boundary: Int, in scalars: [Unicode.Scalar]) -> Int {
        var cursor = boundary - 1
        var count = 0
        while cursor >= 0, graphemeBreak(for: scalars[cursor]) == "Regional_Indicator" {
            count += 1
            cursor -= 1
        }
        return count
    }

    private static func graphemeBreak(for scalar: Unicode.Scalar) -> String {
        propertyValue(for: scalar.value, in: table.graphemeBreakRanges) ?? "Other"
    }

    private static func indicConjunctBreak(for scalar: Unicode.Scalar) -> String? {
        propertyValue(for: scalar.value, in: table.indicConjunctBreakRanges)
    }

    private static func isExtendedPictographic(_ codePoint: UInt32) -> Bool {
        contains(codePoint, in: table.extendedPictographicRanges)
    }

    private static func propertyValue(for codePoint: UInt32, in ranges: [PropertyRange]) -> String? {
        var lowerBound = 0
        var upperBound = ranges.count
        while lowerBound < upperBound {
            let middle = (lowerBound + upperBound) / 2
            let range = ranges[middle]
            if codePoint < range.start {
                upperBound = middle
            } else if codePoint > range.end {
                lowerBound = middle + 1
            } else {
                return range.value
            }
        }
        return nil
    }

    private static func contains(_ codePoint: UInt32, in ranges: [CodePointRange]) -> Bool {
        var lowerBound = 0
        var upperBound = ranges.count
        while lowerBound < upperBound {
            let middle = (lowerBound + upperBound) / 2
            let range = ranges[middle]
            if codePoint < range.start {
                upperBound = middle
            } else if codePoint > range.end {
                lowerBound = middle + 1
            } else {
                return true
            }
        }
        return false
    }
}
