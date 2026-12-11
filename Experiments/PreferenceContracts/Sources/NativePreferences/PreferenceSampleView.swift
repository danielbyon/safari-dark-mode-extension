import ComposableArchitecture
import PreferenceStore
import SwiftUI
import WebKit

/// Edits scoped appearance values and previews them on a local page.
@MainActor
@preconcurrency
public struct PreferenceSampleView: View {
    let store: StoreOf<PreferenceEditor>
    @ObservedObject
    var sample: OfflineSample
    private let address: String
    private let database: URL
    private let scopes: [PreferenceScope]

    @State
    private var preview: PreviewResult?
    @State
    private var attempt = 0
    @State
    private var replacementChoice = Data("inherit".utf8)
    @State
    private var copyNameUnavailable = false

    /// Opens the sample database and selects the host scope for its first edit.
    /// Resolver and renderer bytes come from their respective package build outputs.
    public static func open(
        address: String,
        database: URL,
        resolverBytes: Data,
        rendererScripts: [Data] = [],
        inlineStyleBridgeBytes: Data? = nil
    ) async throws -> Self {
        let article = try OfflineSample(
            resolverBytes: resolverBytes,
            rendererScripts: rendererScripts,
            inlineStyleBridgeBytes: inlineStyleBridgeBytes
        )
        let previewScopes = try [PreferenceScope.global, .device] + (await article.matchingScopes(address: address))
        guard let host = previewScopes.first(where: { $0.kind == .host }) else {
            throw SampleContractError.invalidAppearance
        }

        let readSettings: @Sendable () async throws -> SampleSettings = {
            try await Task.detached { try SampleSettings.read(database: database, scopes: previewScopes) }.value
        }
        let settings = try await readSettings()
        let editor = Store(initialState: PreferenceEditor.State(selected: host, saved: settings)) {
            PreferenceEditor(
                read: readSettings,
                write: { try SampleWrite.apply($0, database: database, scopes: previewScopes) },
                catalogWrite: { try SampleCatalogWrite.apply($0, database: database, scopes: previewScopes) }
            )
        }
        return Self(store: editor, sample: article, address: address, database: database, scopes: previewScopes)
    }

    /// Builds the sample interface for editing stored appearance preferences.
    public var body: some View {
        WithPerceptionTracking {
            let selection = store.selected
            let generation = store.editGeneration
            let catalogName = store.catalogName
            let input = store.refresh == .ready
                ? PreviewInput(saved: store.saved, draft: store.draft, attempt: attempt)
                : nil
            let current = preview?.input == input ? preview : nil
            let resolvedAppearance = current?.appearance ?? preview?.appearance
            let selectedThemeEditor = selection.themeID.flatMap { themeID in
                selection.kind == .theme ? store.saved.editorAppearance(forThemeID: themeID) : nil
            }
            let controlBase = Self.controlAppearance(
                selection: selection,
                currentPreview: current?.appearance,
                previousPreview: resolvedAppearance,
                selectedThemeAppearance: selectedThemeEditor,
                hasDraft: store.draft != nil
            )
            let appearance = current == nil ? controlBase?.applyingDraft(store.draft) : controlBase

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Appearance sample").font(.title2)
                    Text(address).textSelection(.enabled)
                    Picker("Edit settings at", selection: Binding(
                        get: { selection },
                        set: { store.send(.scopeSelected($0)) }
                    )) {
                        ForEach(editableScopes, id: \.self) { scope in
                            Text(scopeLabel(scope)).tag(scope)
                        }
                    }

                    switch store.refresh {
                    case .loading:
                        ProgressView("Reading saved settings")
                    case .failed:
                        Text("Could not read the current saved settings.")
                    case .ready:
                        if let appearance {
                            appearanceControls(appearance)
                            LocalArticle(webView: sample.webView)
                                .id(ObjectIdentifier(sample.webView))
                                .frame(minHeight: 185)
                                .accessibilityLabel("Appearance preview")
                            if let settled = current?.appearance {
                                previewStatus(settled)
                            } else if sample.readiness == .unavailable {
                                Button("Sample unavailable. Retry preview") { attempt += 1 }
                            } else {
                                ProgressView("Updating appearance preview")
                            }
                        } else if sample.readiness == .unavailable {
                            Button("Sample unavailable. Retry preview") { attempt += 1 }
                        } else {
                            ProgressView("Loading appearance preview")
                        }
                    }

                    saveControls(generation)
                    catalogControls(appearance, catalogName: catalogName)

                    if case let .failed(_, reason) = store.submission {
                        Text(saveFailure(reason))
                            .accessibilityIdentifier("appearance-save-status")
                    }
                }
                .padding()
                .frame(maxWidth: 680, alignment: .leading)
            }
            .task(id: input) {
                guard let input else {
                    return
                }

                do {
                    let resolved = try await sample.appearance(address: address, saved: input.saved, draft: input.draft)
                    try Task.checkCancellation()
                    let report = try await sample.display(title: "Field notes", appearance: resolved)
                    try Task.checkCancellation()
                    preview = PreviewResult(input: input, appearance: resolved.applying(report))
                } catch {
                    guard !Task.isCancelled else {
                        return
                    }

                    preview = PreviewResult(input: input, appearance: nil)
                }
            }
            .onDisappear { store.send(.discardTapped(generation)) }
        }
    }

    /// Resolves and paints one draft without writing it to the database.
    func render() async throws -> SampleAppearance {
        guard store.refresh == .ready else {
            throw PreferenceEditor.ReadError.unavailable
        }

        let saved = store.saved
        let draft = store.draft
        let resolved = try await sample.appearance(address: address, saved: saved, draft: draft)
        try Task.checkCancellation()
        guard store.refresh == .ready else {
            throw PreferenceEditor.ReadError.unavailable
        }
        guard store.saved == saved, store.draft == draft else {
            throw CancellationError()
        }

        let report = try await sample.display(title: "Field notes", appearance: resolved)
        return resolved.applying(report)
    }

    private var editableScopes: [PreferenceScope] {
        let savedScopes = scopes.filter { scope in
            switch scope.kind {
            case .global,
                 .host,
                 .page:
                true
            case .domain,
                 .section:
                store.saved.target(scope)?.expected != nil
            case .device,
                 .theme:
                false
            }
        }
        let themeScopes = store.saved.catalog.themes.filter { !$0.isDeleted }.compactMap {
            try? PreferenceScope(kind: .theme, themeID: $0.themeID)
        }
        return savedScopes + themeScopes
    }

    private func appearanceControls(_ appearance: SampleAppearance) -> some View {
        GroupBox("Appearance") {
            VStack(alignment: .leading, spacing: 12) {
                if store.selected.kind == .theme {
                    Text("Editing \(themeName(store.selected.themeID ?? ""))")
                } else {
                    Picker("Theme", selection: themeIDBinding(appearance)) {
                        Text("Graphite").tag(Data("graphite".utf8))
                        Text("Ocean").tag(Data("ocean".utf8))
                        ForEach(activeThemes.map { ThemeOption(entry: $0) }) { option in
                            Text(option.entry.displayName).tag(Data(option.entry.themeID.utf8))
                        }
                    }
                    Text("From \(sourceLabel(appearance, field: "theme"))")
                        .font(.caption)
                    Button("Use Default Theme") { store.send(.fieldEdited(.theme, .null)) }
                }

                Picker("Mode", selection: stringBinding(.mode, appearance, fallback: "adaptive")) {
                    Text("Adaptive").tag("adaptive")
                    Text("Palette").tag("palette")
                }
                Text("From \(sourceLabel(appearance, field: "mode"))")
                    .font(.caption)
                Button("Use Default Mode") { store.send(.fieldEdited(.mode, .null)) }

                Divider()
                colorControl("Background", field: .background, appearance: appearance)
                colorControl("Text", field: .text, appearance: appearance)
                colorControl("Link", field: .link, appearance: appearance)

                Divider()
                adjustmentControl("Brightness", field: .brightness, scale: .brightness, appearance: appearance)
                adjustmentControl("Contrast", field: .contrast, scale: .contrast, appearance: appearance)
                adjustmentControl("Saturation", field: .saturation, scale: .saturation, appearance: appearance)
                adjustmentControl("Warmth", field: .warmth, scale: .warmth, appearance: appearance)
                adjustmentControl("Image dimming", field: .imageDimming, scale: .imageDimming, appearance: appearance)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func colorControl(
        _ title: String,
        field: PreferenceEditor.EditableField,
        appearance: SampleAppearance
    ) -> some View {
        let fieldName = field.rawValue
        return VStack(alignment: .leading, spacing: 5) {
            HStack {
                TextField("\(title) color", text: stringBinding(field, appearance))
                    .textFieldStyle(.roundedBorder)
                    .accessibilityLabel("\(title) color")
                    .accessibilityHint("Enter a CSS color value for this scope.")
                Button("Use Default \(title)") { store.send(.fieldEdited(field, .null)) }
            }
            Text("From \(sourceLabel(appearance, field: fieldName))")
                .font(.caption)
            if appearance.unsupportedColorFields.contains(fieldName) {
                Text(
                    "The saved \(title.lowercased()) color is not accepted by this renderer. "
                        + "The preview uses the next valid theme or built-in color; the saved value is unchanged."
                )
                .font(.caption)
                .foregroundStyle(.orange)
                .accessibilityIdentifier("unsupported-\(fieldName)-warning")
            }
        }
    }

    private func adjustmentControl(
        _ title: String,
        field: PreferenceEditor.EditableField,
        scale: AppearanceSliderScale,
        appearance: SampleAppearance
    ) -> some View {
        let fieldName = field.rawValue
        let raw = numberValue(field, appearance, fallback: scale.neutral)
        let displayValue = min(max(raw, scale.range.lowerBound), scale.range.upperBound)
        return VStack(alignment: .leading, spacing: 4) {
            Slider(
                value: Binding(
                    get: { displayValue },
                    set: { store.send(.fieldEdited(field, .number($0))) }
                ),
                in: scale.range,
                step: 1
            ) {
                Text(title)
            } minimumValueLabel: {
                Text("\(Int(scale.range.lowerBound))")
            } maximumValueLabel: {
                Text("\(Int(scale.range.upperBound))")
            }
            .accessibilityLabel(title)
            .accessibilityValue("\(Self.adjustmentDisplayValue(raw)) percent")
            .accessibilityHint(
                "Allowed adjustment range: \(Int(scale.range.lowerBound)) to \(Int(scale.range.upperBound)) percent."
            )

            HStack {
                Text("\(Self.adjustmentDisplayValue(raw))% · From \(sourceLabel(appearance, field: fieldName))")
                    .font(.caption)
                Spacer()
                Button("Use Default \(title)") { store.send(.fieldEdited(field, .null)) }
            }
            if !scale.range.contains(raw) {
                Text(
                    "Saved value \(raw.formatted())% is outside this control's range. It is preserved until you move the slider."
                )
                .font(.caption)
                .accessibilityIdentifier("out-of-range-\(fieldName)-warning")
            }
            if appearance.unsupportedTransformFields.contains(fieldName) {
                Text("The preview uses the next supported theme or built-in adjustment. The saved value is unchanged.")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
    }

    /// Formats stored values for both slider labels without losing fractions or trapping on extremes.
    static func adjustmentDisplayValue(_ raw: Double) -> String {
        guard raw.isFinite,
              raw >= Double(Int.min),
              raw < Double(Int.max),
              raw.rounded(.towardZero) == raw
        else {
            return String(raw)
        }

        return String(Int(raw))
    }

    private func previewStatus(_ appearance: SampleAppearance) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            if appearance.unsupportedColorFields.isEmpty {
                Text("Colors are rendered from the selected scope and theme.")
            }
            if let ratio = appearance.contrastRatio {
                if ratio < 4.5 {
                    Text(
                        "Low contrast: the sample measures \(ratio.formatted(.number.precision(.fractionLength(1)))):1. "
                            + "Normal text needs 4.5:1 for WCAG AA."
                    )
                    .foregroundStyle(.orange)
                    .accessibilityIdentifier("low-contrast-warning")
                    LowContrastRecoveryNotice(findings: contrastFindings(appearance))
                    Button("Preview readable colors here") { applyReadableColors() }
                } else {
                    Text("Text and link contrast: \(ratio.formatted(.number.precision(.fractionLength(1)))):1.")
                }
            } else {
                Text("Contrast could not be measured. Use the color controls or restore the theme colors.")
                    .foregroundStyle(.orange)
            }
        }
        .font(.caption)
    }

    private func saveControls(_ generation: Int) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Button(saveLabel) { store.send(.saveTapped(.selected)) }
                if store.selected.kind == .host || store.selected.kind == .page {
                    Button("Save as Default") { store.send(.saveTapped(.global)) }
                }
            }
            .disabled(store.draft == nil || store.submission.isSaving || store.catalogSubmission.isSaving)
            HStack {
                Button("Discard") { store.send(.discardTapped(generation)) }
                    .disabled(store.draft == nil)
                Button(store.refresh == .failed ? "Retry reading saved settings" : "Refresh saved settings") {
                    store.send(.refreshTapped)
                }
            }
        }
    }

    private func catalogControls(_ appearance: SampleAppearance?, catalogName: String) -> some View {
        let selectedTheme = Self.selectedThemeID(selection: store.selected, resolvedAppearance: appearance)
        let selectedCustomTheme = activeThemes.first { PreferenceScope.themeIDsMatch($0.themeID, selectedTheme) }
        let displayedName = catalogName.isEmpty ? selectedCustomTheme?.requestedName ?? "" : catalogName

        return GroupBox("Custom themes") {
            VStack(alignment: .leading, spacing: 10) {
                TextField("Theme name", text: Binding(
                    get: { displayedName },
                    set: { store.send(.catalogNameEdited($0)) }
                ))
                .textFieldStyle(.roundedBorder)
                .accessibilityLabel("Theme name")
                .accessibilityHint(
                    "Names are trimmed, normalized to NFC, limited to 64 grapheme clusters, and unique under Unicode 16 case folding."
                )
                Text(
                    "Copy suggestions append ‘Copy’ and a number when needed. "
                        + "The name is shortened by whole grapheme clusters to stay within 64."
                )
                .font(.caption)

                HStack {
                    Button("Create Theme") {
                        let action = ThemeCatalogAction.create(
                            name: store.catalogName,
                            appearance: appearance?.catalogFields ?? Self.readableThemeFields
                        )
                        submitCatalog(action, targetThemeID: nil)
                    }
                    .disabled(store.catalogName.isEmpty || store.catalogSubmission.isSaving || store.submission
                        .isSaving)

                    Button("Duplicate Current Theme") { duplicateTheme(selectedTheme) }
                        .disabled(appearance == nil || store.catalogSubmission.isSaving || store.submission.isSaving)

                    if selectedCustomTheme != nil {
                        Button("Rename Current Theme") {
                            submitCatalog(.rename(name: store.catalogName), targetThemeID: selectedTheme)
                        }
                        .disabled(store.catalogName.isEmpty || store.catalogSubmission.isSaving || store.submission
                            .isSaving)
                    }
                }

                if copyNameUnavailable {
                    Text("Could not suggest a copy name. Enter a name and retry.")
                        .foregroundStyle(.orange)
                }

                if let selectedCustomTheme {
                    Picker("Replacement for saved references", selection: $replacementChoice) {
                        Text("Inherit the broader theme").tag(Data("inherit".utf8))
                        Text("Graphite").tag(Data("graphite".utf8))
                        Text("Ocean").tag(Data("ocean".utf8))
                        ForEach(activeThemes.filter {
                            !PreferenceScope.themeIDsMatch($0.themeID, selectedCustomTheme.themeID)
                        }
                        .map { ThemeOption(entry: $0) }) { option in
                            Text(option.entry.displayName).tag(option.id)
                        }
                    }
                    Button("Delete Current Theme") {
                        let replacement: ThemeCatalogReplacement
                        if replacementChoice == Data("inherit".utf8) {
                            replacement = .inherit
                        } else if let replacementID = String(data: replacementChoice, encoding: .utf8) {
                            replacement = .replace(with: replacementID)
                        } else {
                            return
                        }
                        submitCatalog(.delete(replacement: replacement), targetThemeID: selectedCustomTheme.themeID)
                    }
                    .disabled(store.catalogSubmission.isSaving || store.submission.isSaving)
                }

                ForEach(activeThemes.map { ThemeOption(entry: $0) }) { option in
                    Text("\(option.entry.displayName) · \(option.entry.themeID)")
                        .accessibilityLabel("Theme \(option.entry.displayName)")
                }
                ForEach(store.saved.catalog.themes.filter(\.isDeleted), id: \.themeID) { theme in
                    Text(
                        "\(theme.requestedName) is retired; its references now \(replacementDescription(theme.replacement))."
                    )
                    .font(.caption)
                    .accessibilityIdentifier("retired-theme-\(theme.themeID)")
                }

                switch store.catalogSubmission {
                case .idle:
                    EmptyView()
                case .saving:
                    ProgressView("Saving theme change")
                case let .failed(operation, error):
                    Text(catalogFailure(error))
                        .accessibilityIdentifier("theme-catalog-status")
                    Button("Retry Theme Change") {
                        store.send(.catalogTapped(themeID: operation.themeID, action: operation.action))
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func duplicateTheme(_ sourceThemeID: String) {
        let databaseURL = database
        let customThemeExists = activeThemes.contains { PreferenceScope.themeIDsMatch($0.themeID, sourceThemeID) }
        Task { @MainActor in
            do {
                let suggestion = try await Task.detached {
                    try PreferenceStore.open(at: databaseURL).suggestedCopyName(for: sourceThemeID)
                }
                .value
                copyNameUnavailable = false
                let name = store.catalogName.isEmpty ? suggestion : store.catalogName
                store.send(.catalogNameEdited(name))
                guard let action = Self.duplicationAction(
                    sourceThemeID: sourceThemeID,
                    name: name,
                    customThemeExists: customThemeExists
                ) else {
                    copyNameUnavailable = true
                    return
                }

                submitCatalog(action, targetThemeID: nil)
            } catch {
                copyNameUnavailable = true
            }
        }
    }

    private func submitCatalog(_ action: ThemeCatalogAction, targetThemeID: String?) {
        let previous: ThemeCatalogOperation?
        if case let .failed(operation, _) = store.catalogSubmission {
            previous = operation
        } else {
            previous = nil
        }
        let themeID = Self.retryableThemeID(
            previous: previous,
            action: action,
            targetThemeID: targetThemeID,
            baseRevision: store.saved.revision
        ) ?? targetThemeID ?? UUID().uuidString
        store.send(.catalogTapped(themeID: themeID, action: action))
    }

    private func applyReadableColors() {
        if store.selected.kind != .theme {
            store.send(.fieldEdited(.theme, .string("graphite")))
        }
        for (field, value) in Self.readableThemeFields where ["background", "text", "link"].contains(field) {
            if let editableField = PreferenceEditor.EditableField(rawValue: field) {
                store.send(.fieldEdited(editableField, value))
            }
        }
    }

    /// Connects a string control to its editable value and sends changes to the store.
    func stringBinding(
        _ field: PreferenceEditor.EditableField,
        _ appearance: SampleAppearance,
        fallback: String = ""
    ) -> Binding<String> {
        Binding(
            get: { appearance.string(field.rawValue, fallback: fallback) },
            set: { store.send(.fieldEdited(field, .string($0))) }
        )
    }

    private func themeIDBinding(_ appearance: SampleAppearance) -> Binding<Data> {
        Binding(
            get: { Data(appearance.string("theme", fallback: "graphite").utf8) },
            set: { bytes in
                guard let themeID = String(data: bytes, encoding: .utf8) else {
                    return
                }

                store.send(.fieldEdited(.theme, .string(themeID)))
            }
        )
    }

    private func numberValue(
        _ field: PreferenceEditor.EditableField,
        _ appearance: SampleAppearance,
        fallback: Double
    ) -> Double {
        return appearance.number(field.rawValue, fallback: fallback)
    }

    private func sourceLabel(_ appearance: SampleAppearance, field: String) -> String {
        guard let scope = appearance.source(field) else {
            return "built-in default"
        }

        return scopeLabel(scope)
    }

    private func contrastFindings(_ appearance: SampleAppearance) -> [AppearanceContrastFinding] {
        appearance.lowContrastFields.compactMap { field in
            guard let ratio = appearance.contrastRatios[field] else {
                return nil
            }

            return AppearanceContrastFinding(
                field: field,
                ratio: ratio,
                foregroundSource: colorSourceLabel(appearance, field: field),
                backgroundSource: colorSourceLabel(appearance, field: "background")
            )
        }
    }

    private func colorSourceLabel(_ appearance: SampleAppearance, field: String) -> String {
        guard let scope = appearance.colorSources[field] else {
            return "built-in default"
        }

        return scopeLabel(scope)
    }

    private var activeThemes: [ThemeCatalogEntry] {
        store.saved.catalog.themes.filter { !$0.isDeleted }
    }

    private func themeName(_ id: String) -> String {
        if id == "graphite" {
            return "Graphite"
        }
        if id == "ocean" {
            return "Ocean"
        }
        return activeThemes.first { PreferenceScope.themeIDsMatch($0.themeID, id) }?.displayName ?? id
    }

    private func scopeLabel(_ scope: PreferenceScope) -> String {
        switch scope.kind {
        case .global:
            "All websites"
        case .device:
            "This device"
        case .host:
            "This website · \(scope.host ?? "")"
        case .page:
            "This page · \(scope.path ?? "")"
        case .domain:
            "Domain · \(scope.host ?? "")"
        case .section:
            "Section · \(scope.path ?? "")"
        case .theme:
            "Theme · \(themeName(scope.themeID ?? ""))"
        }
    }

    private var saveLabel: String {
        switch store.selected.kind {
        case .global:
            "Save Default"
        case .host:
            "Save for This Website"
        case .page:
            "Save for This Page"
        case .theme:
            "Save Theme Changes"
        case .device,
             .domain,
             .section:
            "Save Changes"
        }
    }

    private func saveFailure(_ error: PreferenceEditor.WriteError) -> String {
        switch error {
        case .conflict:
            "This setting changed elsewhere. Refresh, then discard this draft before editing again."
        case .themeRetired:
            "This theme was retired elsewhere. Refresh the catalog before editing again."
        case .invalidReceipt:
            "The store could not verify the save result. Retry the same save."
        default:
            "Save unconfirmed. Retry the save to check its result."
        }
    }

    private func catalogFailure(_ error: PreferenceEditor.WriteError) -> String {
        switch error {
        case .conflict:
            "The theme catalog changed elsewhere. Refresh before trying this change again."
        case .duplicateName:
            "That theme name is already in use. Choose another name."
        case .invalidName:
            "Use 1–64 grapheme clusters and remove control characters."
        case .themeRetired:
            "That theme was retired elsewhere. Refresh the catalog."
        case .invalidReceipt:
            "The store could not verify the theme change. Retry the same operation."
        case .storeFailure:
            "Theme change unconfirmed. Retry to check its result."
        }
    }

    private func replacementDescription(_ replacement: ThemeCatalogReplacement?) -> String {
        switch replacement {
        case let .replace(with: themeID)?:
            "use \(themeName(themeID))"
        case .some(.inherit):
            "inherit the broader selection"
        case nil:
            "inherit the broader selection"
        }
    }

    private static let readableThemeFields: [String: PreferenceValue] = [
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

    /// Copies a built-in's stored appearance through the same catalog creation operation as a custom copy.
    package static func duplicationAction(
        sourceThemeID: String,
        name: String,
        customThemeExists: Bool
    ) -> ThemeCatalogAction? {
        if customThemeExists {
            return .duplicate(sourceThemeID: sourceThemeID, name: name)
        }
        let appearance: [String: PreferenceValue]
        if PreferenceScope.themeIDsMatch(sourceThemeID, "graphite") {
            appearance = readableThemeFields
        } else if PreferenceScope.themeIDsMatch(sourceThemeID, "ocean") {
            appearance = [
                "mode": .string("palette"),
                "background": .string("#102030"),
                "text": .string("#e0f4ff"),
                "link": .string("#62d2ed"),
                "brightness": .number(100),
                "contrast": .number(100),
                "saturation": .number(100),
                "warmth": .number(0),
                "imageDimming": .number(0),
            ]
        } else {
            return nil
        }
        return .create(name: name, appearance: appearance)
    }

    /// Reuses an operation's theme ID only while its action, target, and revision still match.
    package static func retryableThemeID(
        previous: ThemeCatalogOperation?,
        action: ThemeCatalogAction,
        targetThemeID: String?,
        baseRevision: Int
    ) -> String? {
        guard let previous,
              previous.action == action,
              previous.baseRevision == baseRevision else {
            return nil
        }
        guard let targetThemeID else {
            return previous.themeID
        }

        return PreferenceScope.themeIDsMatch(previous.themeID, targetThemeID) ? previous.themeID : nil
    }

    static func selectedThemeID(
        selection: PreferenceScope,
        resolvedAppearance: SampleAppearance?
    ) -> String {
        if selection.kind == .theme, let themeID = selection.themeID {
            return themeID
        }
        return resolvedAppearance?.string("theme", fallback: "graphite") ?? "graphite"
    }

    /// Keeps a page's resolved appearance separate from the theme selected for editing.
    static func controlAppearance(
        selection: PreferenceScope,
        currentPreview: SampleAppearance?,
        previousPreview: SampleAppearance?,
        selectedThemeAppearance: SampleAppearance?,
        hasDraft: Bool
    ) -> SampleAppearance? {
        guard selection.kind == .theme else {
            return currentPreview ?? previousPreview
        }

        if hasDraft {
            return currentPreview ?? selectedThemeAppearance ?? previousPreview
        }
        return selectedThemeAppearance ?? currentPreview ?? previousPreview
    }

    private struct ThemeOption: Identifiable {
        let entry: ThemeCatalogEntry

        var id: Data {
            Data(entry.themeID.utf8)
        }
    }

    private struct PreviewInput: Equatable {
        let saved: SampleSettings
        let draft: PreferenceEditor.Draft?
        let attempt: Int
    }

    private struct PreviewResult {
        let input: PreviewInput
        let appearance: SampleAppearance?
    }
}

#if os(macOS)
private struct LocalArticle: NSViewRepresentable {
    let webView: WKWebView
    func makeNSView(context _: Context) -> WKWebView {
        webView
    }

    func updateNSView(_: WKWebView, context _: Context) {}
}
#else
private struct LocalArticle: UIViewRepresentable {
    let webView: WKWebView
    func makeUIView(context _: Context) -> WKWebView {
        webView
    }

    func updateUIView(_: WKWebView, context _: Context) {}
}
#endif
