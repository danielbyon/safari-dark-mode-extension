import Foundation
import PreferenceStore

enum SampleContractError: Error, Equatable {
    case resolver(String)
    case inconsistentRead
    case invalidAppearance
}

struct SampleRenderReport: Equatable {
    let contrastRatios: [String: Double]
    let unsupportedTransformFields: Set<String>

    var contrastRatio: Double? {
        contrastRatios.values.filter { $0.isFinite }.min()
    }
}

struct SampleAppearance: Equatable {
    let fields: [String: PreferenceValue]
    let sources: [String: PreferenceScope]
    let colorSources: [String: PreferenceScope]
    let renderedFields: [String: PreferenceValue]
    let unsupportedColorFields: Set<String>
    let unsupportedTransformFields: Set<String>
    let contrastRatios: [String: Double]

    init(
        fields: [String: PreferenceValue],
        sources: [String: PreferenceScope],
        colorSources: [String: PreferenceScope],
        unsupportedColorFields: Set<String>,
        unsupportedTransformFields: Set<String> = [],
        contrastRatios: [String: Double] = [:],
        renderedFields: [String: PreferenceValue] = [:]
    ) {
        self.fields = fields
        self.sources = sources
        self.colorSources = colorSources
        self.renderedFields = renderedFields
        self.unsupportedColorFields = unsupportedColorFields
        self.unsupportedTransformFields = unsupportedTransformFields
        self.contrastRatios = contrastRatios
    }

    func string(_ field: String, fallback: String = "") -> String {
        guard case let .string(value) = fields[field] else {
            return fallback
        }

        return value
    }

    func number(_ field: String, fallback: Double) -> Double {
        guard case let .number(value) = fields[field] else {
            return fallback
        }

        return value
    }

    func renderedString(_ field: String, fallback: String = "") -> String {
        guard case let .string(value) = renderedFields[field] else {
            return fallback
        }

        return value
    }

    func renderedNumber(_ field: String, fallback: Double) -> Double {
        guard case let .number(value) = renderedFields[field] else {
            return fallback
        }

        return value
    }

    func source(_ field: String) -> PreferenceScope? {
        sources[field]
    }

    var contrastRatio: Double? {
        contrastRatios.values.filter { $0.isFinite }.min()
    }

    var lowContrastFields: [String] {
        ["text", "link"].filter { field in
            guard let ratio = contrastRatios[field], ratio.isFinite else {
                return false
            }

            return ratio < 4.5
        }
    }

    /// Builds renderer input without changing the effective values shown by the editor.
    func rendererProjection() -> Self {
        var projectedFields = fields
        for (field, value) in renderedFields {
            projectedFields[field] = value
        }
        var projectedUnsupportedTransforms = unsupportedTransformFields
        for field in ["brightness", "contrast", "saturation", "warmth", "imageDimming"] {
            guard let scale = AppearanceSliderScale.scale(for: field),
                  case let .number(value) = fields[field],
                  !scale.range.contains(value) else {
                continue
            }

            projectedUnsupportedTransforms.insert(field)
            if renderedFields[field] == nil {
                projectedFields[field] = .number(scale.neutral)
            }
        }
        return Self(
            fields: projectedFields,
            sources: sources,
            colorSources: colorSources,
            unsupportedColorFields: unsupportedColorFields,
            unsupportedTransformFields: projectedUnsupportedTransforms,
            renderedFields: renderedFields
        )
    }

    /// Keeps controls on the latest draft values while WebKit resolves the next preview.
    func applyingDraft(_ draft: PreferenceEditor.Draft?) -> Self {
        guard let draft else {
            return self
        }

        var updatedFields = fields
        var updatedSources = sources
        var updatedColorSources = colorSources
        var updatedRenderedFields = renderedFields
        var updatedUnsupportedColors = unsupportedColorFields
        var updatedUnsupportedTransforms = unsupportedTransformFields
        for (editableField, value) in draft.fields {
            let field = editableField.rawValue
            if case .null = value {
                continue
            }
            let valueChanged = updatedFields[field] != value
            updatedFields[field] = value
            updatedSources[field] = draft.target.scope
            if valueChanged {
                updatedRenderedFields.removeValue(forKey: field)
            }
            if let scale = AppearanceSliderScale.scale(for: field),
               case let .number(number) = value {
                if scale.range.contains(number) {
                    updatedUnsupportedTransforms.remove(field)
                } else {
                    updatedUnsupportedTransforms.insert(field)
                }
            }
            if ["background", "text", "link"].contains(field) {
                updatedColorSources[field] = draft.target.scope
                if valueChanged {
                    updatedUnsupportedColors.remove(field)
                }
            }
        }
        return Self(
            fields: updatedFields,
            sources: updatedSources,
            colorSources: updatedColorSources,
            unsupportedColorFields: updatedUnsupportedColors,
            unsupportedTransformFields: updatedUnsupportedTransforms,
            contrastRatios: contrastRatios,
            renderedFields: updatedRenderedFields
        )
    }

    var catalogFields: [String: PreferenceValue] {
        let themeFields: Set = [
            "mode",
            "background",
            "text",
            "link",
            "brightness",
            "contrast",
            "saturation",
            "warmth",
            "imageDimming",
        ]
        return fields.filter { themeFields.contains($0.key) }
    }

    func applying(_ report: SampleRenderReport) -> Self {
        Self(
            fields: fields,
            sources: sources,
            colorSources: colorSources,
            unsupportedColorFields: unsupportedColorFields,
            unsupportedTransformFields: unsupportedTransformFields.union(report.unsupportedTransformFields),
            contrastRatios: report.contrastRatios,
            renderedFields: renderedFields
        )
    }
}

/// The host names the records its sample needs. One SQLite read transaction supplies their values and revision.
struct SampleSettings: Equatable, Sendable {
    let revision: Int
    let rows: [PreferenceSnapshot]
    let catalog: ThemeCatalogSnapshot

    private static let graphiteFields: [String: PreferenceValue] = [
        "mode": .string("adaptive"),
        "background": .string("#202124"),
        "text": .string("#e8eaed"),
        "link": .string("#90bfff"),
        "brightness": .number(100),
        "contrast": .number(100),
        "saturation": .number(100),
        "warmth": .number(0),
        "imageDimming": .number(0),
    ]

    init(revision: Int, rows: [PreferenceSnapshot], catalog: ThemeCatalogSnapshot? = nil) {
        self.revision = revision
        self.rows = rows
        self.catalog = catalog ?? ThemeCatalogSnapshot(revision: revision, themes: [])
    }

    static func read(database: URL, scopes: [PreferenceScope]) throws -> Self {
        let store = try PreferenceStore.open(at: database, verifiedDomains: verifiedDomains(in: scopes))
        for _ in 0 ..< 2 {
            let catalogSnapshot = try store.readThemeCatalog()
            var requestedScopes = scopes
            for theme in catalogSnapshot.themes where !theme.isDeleted {
                let scope = try PreferenceScope(kind: .theme, themeID: theme.themeID)
                if !requestedScopes.contains(where: { sameScope($0, scope) }) {
                    requestedScopes.append(scope)
                }
            }
            let snapshot = try store.read(scopes: requestedScopes)
            if snapshot.revision == catalogSnapshot.revision {
                return Self(revision: snapshot.revision, rows: snapshot.rows, catalog: catalogSnapshot)
            }
        }
        throw SampleContractError.inconsistentRead
    }

    func target(_ scope: PreferenceScope) -> PreferenceTarget? {
        rows.first { Self.sameScope($0.scope, scope) }
            .map { PreferenceTarget(scope: scope, expected: $0.incarnation) }
    }

    func editorAppearance(forThemeID themeID: String) -> SampleAppearance? {
        guard let row = rows.first(where: {
            $0.scope.kind == .theme && PreferenceScope.themeIDsMatch($0.scope.themeID ?? "", themeID)
        }), row.incarnation != nil,
        let themeScope = try? PreferenceScope(kind: .theme, themeID: themeID),
        let graphiteScope = try? PreferenceScope(kind: .theme, themeID: "graphite")
        else {
            return nil
        }

        var fields = Self.graphiteFields
        fields["theme"] = .string(themeID)
        var sources = Dictionary(uniqueKeysWithValues: Self.graphiteFields.keys.map { ($0, graphiteScope) })
        for (field, value) in row.fields where Self.graphiteFields[field] != nil {
            fields[field] = value
            sources[field] = themeScope
        }
        return SampleAppearance(
            fields: fields,
            sources: sources,
            colorSources: Dictionary(uniqueKeysWithValues: ["background", "text", "link"].map {
                ($0, sources[$0] ?? graphiteScope)
            }),
            unsupportedColorFields: []
        )
    }

    private static func verifiedDomains(in scopes: [PreferenceScope]) -> Set<PreferenceScope> {
        Set(scopes.filter { $0.kind == .domain })
    }

    private static func sameScope(_ lhs: PreferenceScope, _ rhs: PreferenceScope) -> Bool {
        if lhs.kind == .theme || rhs.kind == .theme {
            return lhs.kind == .theme && rhs.kind == .theme &&
                PreferenceScope.themeIDsMatch(lhs.themeID ?? "", rhs.themeID ?? "")
        }
        return lhs == rhs
    }
}

struct SampleWrite: Sendable {
    let receipt: PreferenceSnapshot
    let settings: SampleSettings

    /// A replay can return an old receipt. A separate read supplies current values for the preview.
    static func apply(_ operation: PreferenceOperation, database: URL, scopes: [PreferenceScope]) throws -> Self {
        let store = try PreferenceStore.open(
            at: database,
            verifiedDomains: Set(scopes.filter { $0.kind == .domain })
        )
        let committed = try store.apply(operation)
        return try Self(receipt: committed, settings: SampleSettings.read(database: database, scopes: scopes))
    }
}

struct SampleCatalogWrite: Equatable, Sendable {
    let receipt: ThemeCatalogReceipt
    let settings: SampleSettings

    static func apply(
        _ operation: ThemeCatalogOperation,
        database: URL,
        scopes: [PreferenceScope]
    ) throws -> Self {
        let store = try PreferenceStore.open(
            at: database,
            verifiedDomains: Set(scopes.filter { $0.kind == .domain })
        )
        let appliedReceipt = try store.applyThemeCatalog(operation)
        let updatedSettings = try SampleSettings.read(database: database, scopes: scopes)
        return Self(receipt: appliedReceipt, settings: updatedSettings)
    }
}

extension OfflineSample {
    /// The shared resolver owns URL identity, including IDNA, encoded paths and suffix boundaries.
    func identity(kind: String, address: String) async throws -> PreferenceScope {
        try await decoded(["op": "identity", "kind": kind, "url": address], as: PreferenceScope.self)
    }

    /// Asks the shared resolver to derive the canonical scopes that may apply to this address.
    func matchingScopes(address: String) async throws -> [PreferenceScope] {
        try await decoded(["op": "matching-scopes", "url": address], as: [PreferenceScope].self)
    }

    /// Resolves one coherent snapshot, then asks WebKit which CSS colors it accepts for rendering.
    func appearance(
        address: String,
        saved: SampleSettings,
        draft: PreferenceEditor.Draft?
    ) async throws -> SampleAppearance {
        struct Record: Encodable {
            var scope: PreferenceScope
            var fields: [String: PreferenceValue]
        }
        struct Saved: Encodable {
            var revision: Int
            var records: [Record]
            var replacements: [Replacement]
        }
        struct Replacement: Encodable {
            var retiredID: String
            var replacement: PreferenceValue
        }
        struct Patch: Encodable {
            var scope: PreferenceScope
            var edits: [String: PreferenceValue]
        }
        struct Request: Encodable {
            let op = "render"
            let source = "committed"
            var url: String
            var saved: Saved
            var draft: Patch?
        }
        struct ColorCandidate: Decodable {
            var value: String
            var source: PreferenceScope
        }
        struct NumericCandidate: Decodable {
            var value: Double
            var source: PreferenceScope
        }
        struct Response: Decodable {
            var revision: Int
            var appearance: [String: PreferenceValue]
            var sources: [String: PreferenceScope]
            var colorCandidates: [String: [ColorCandidate]]
            var numericCandidates: [String: [NumericCandidate]]
        }

        let records = saved.rows.filter { $0.incarnation != nil }.map { Record(scope: $0.scope, fields: $0.fields) }
        var replacements: [Replacement] = []
        for theme in saved.catalog.themes where theme.isDeleted {
            switch theme.replacement {
            case let .replace(with: themeID)?:
                replacements.append(Replacement(retiredID: theme.themeID, replacement: .string(themeID)))
            case .some(.inherit):
                replacements.append(Replacement(retiredID: theme.themeID, replacement: .null))
            case nil:
                break
            }
        }
        let request = Request(
            url: address,
            saved: Saved(revision: saved.revision, records: records, replacements: replacements),
            draft: draft.map { Patch(scope: $0.target.scope, edits: $0.operationEdits) }
        )
        let result = try await decoded(request, as: Response.self)
        guard result.revision == saved.revision else {
            throw SampleContractError.inconsistentRead
        }

        let fields = result.appearance
        var colorSources: [String: PreferenceScope] = [:]
        var renderedFields: [String: PreferenceValue] = [:]
        var unsupportedColors = Set<String>()
        for field in ["background", "text", "link"] {
            let candidates = result.colorCandidates[field] ?? []
            guard let index = try await firstAcceptedCSSColor(in: candidates.map(\.value)),
                  candidates.indices.contains(index) else {
                throw SampleContractError.invalidAppearance
            }

            renderedFields[field] = .string(candidates[index].value)
            colorSources[field] = candidates[index].source
            if index > 0 {
                unsupportedColors.insert(field)
            }
        }
        var unsupportedTransforms = Set<String>()
        for field in ["brightness", "contrast", "saturation", "warmth", "imageDimming"] {
            guard let scale = AppearanceSliderScale.scale(for: field),
                  let candidates = result.numericCandidates[field],
                  let index = candidates.firstIndex(where: { scale.range.contains($0.value) }) else {
                throw SampleContractError.invalidAppearance
            }

            renderedFields[field] = .number(candidates[index].value)
            if index > 0 {
                unsupportedTransforms.insert(field)
            }
        }

        return SampleAppearance(
            fields: fields,
            sources: result.sources,
            colorSources: colorSources,
            unsupportedColorFields: unsupportedColors,
            unsupportedTransformFields: unsupportedTransforms,
            renderedFields: renderedFields
        )
    }

    private func decoded<T: Decodable>(_ request: some Encodable, as type: T.Type) async throws -> T {
        let output = try await evaluate(JSONEncoder().encode(request))
        let decoder = JSONDecoder()
        if let rejection = try? decoder.decode([String: String].self, from: output), let code = rejection["error"] {
            throw SampleContractError.resolver(code)
        }
        return try decoder.decode(type, from: output)
    }
}
