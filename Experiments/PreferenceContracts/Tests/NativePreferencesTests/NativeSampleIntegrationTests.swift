#if os(macOS)
import AppKit
import ComposableArchitecture
import PreferenceStore
import SwiftUI
import XCTest
@testable import NativePreferences

@MainActor
final class NativeSampleIntegrationTests: XCTestCase {
    private func openSample(
        _ database: SampleDatabase,
        address: String = "https://www.example.com/docs"
    ) async throws -> PreferenceSampleView {
        try await withDependencies { $0.uuid = .incrementing } operation: {
            try await PreferenceSampleView.open(
                address: address,
                database: database.url,
                resolverBytes: ResolverFixtures.bundle(),
                rendererScripts: RendererFixtures.scripts(),
                inlineStyleBridgeBytes: RendererFixtures.inlineStyleBridge()
            )
        }
    }

    private func waitForSampleView(_ view: PreferenceSampleView, in host: NSView) async throws -> Bool {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(5))
        while clock.now < deadline {
            host.layoutSubtreeIfNeeded()
            if view.sample.webView.isDescendant(of: host) {
                return true
            }
            try await Task.sleep(for: .milliseconds(10))
        }
        host.layoutSubtreeIfNeeded()
        return view.sample.webView.isDescendant(of: host)
    }

    func testSamplePreviewStaysMountedWhileAppearanceControlsUpdate() async throws {
        _ = NSApplication.shared
        let database = try SampleDatabase()
        let savedBeforePreview = try database.settings()
        let view = try await openSample(database)
        view.store.send(.fieldEdited(.brightness, .number(110)))
        let host = NSHostingView(rootView: view)
        host.frame.size = host.fittingSize
        host.layoutSubtreeIfNeeded()

        let mounted = try await waitForSampleView(view, in: host)
        XCTAssertTrue(mounted)

        view.store.send(.fieldEdited(.brightness, .number(120)))
        host.layoutSubtreeIfNeeded()

        XCTAssertTrue(view.sample.webView.isDescendant(of: host))
        XCTAssertEqual(try database.settings(), savedBeforePreview)
    }

    func testNativeHostReadsNestedScopesAndRemovingOneRevealsTheNextOwner() async throws {
        _ = NSApplication.shared
        let db = try SampleDatabase()
        let address = "https://www.example.com/docs/guides/intro"
        let identity = try OfflineSample(resolverBytes: ResolverFixtures.bundle())
        let domain = try await identity.identity(kind: "domain", address: address)
        let docs = try PreferenceScope(kind: .section, host: "www.example.com", path: "/docs")
        let guides = try PreferenceScope(kind: .section, host: "www.example.com", path: "/docs/guides")
        _ = try db.commit(domain, ["background": .string("#202830")], verifiedDomains: [domain])
        _ = try db.commit(db.host, ["link": .string("green")])
        _ = try db.commit(docs, ["link": .string("teal")])
        _ = try db.commit(guides, ["text": .string("ivory")])

        let view = try await openSample(db, address: address)
        let before = try await view.render()
        XCTAssertEqual(before.source("background"), domain)
        XCTAssertEqual(before.source("link"), docs)
        XCTAssertEqual(before.source("text"), guides)
        XCTAssertNotNil(view.store.saved.target(domain))
        XCTAssertNotNil(view.store.saved.target(docs))
        XCTAssertNotNil(view.store.saved.target(guides))

        view.store.send(.scopeSelected(docs))
        view.store.send(.fieldEdited(.link, .null))
        let after = try await view.render()
        XCTAssertEqual(after.string("link"), "green")
        XCTAssertEqual(after.source("link"), db.host)
        XCTAssertEqual(
            try PreferenceStore.open(at: db.url, verifiedDomains: [domain]).read(domain).fields,
            ["background": .string("#202830")]
        )
        XCTAssertEqual(try PreferenceStore.open(at: db.url).read(guides).fields, ["text": .string("ivory")])
        XCTAssertEqual(try db.settings().revision, 4)
    }

    func testSelectingThemeBeforeEditingKeepsControlsAndCatalogTargetOnThatTheme() async throws {
        _ = NSApplication.shared
        let db = try SampleDatabase()
        let firstID = "page-theme-a"
        let secondID = "page-theme-b"
        _ = try db.catalogWrite(ThemeCatalogOperation(
            operationID: UUID().uuidString,
            baseRevision: 0,
            themeID: firstID,
            action: .create(name: "Page A", appearance: ["link": .string("red")])
        ))
        let second = try db.catalogWrite(ThemeCatalogOperation(
            operationID: UUID().uuidString,
            baseRevision: 1,
            themeID: secondID,
            action: .create(name: "Page B", appearance: ["link": .string("purple")])
        ))
        _ = try db.commit(db.page, ["theme": .string(firstID)])
        let view = try await openSample(db)
        let pageAppearance = try await view.render()
        let selectedScope = try PreferenceScope(kind: .theme, themeID: secondID)

        view.store.send(.scopeSelected(selectedScope))

        let editorTheme = try XCTUnwrap(view.store.saved.editorAppearance(forThemeID: secondID))
        let controls = try XCTUnwrap(PreferenceSampleView.controlAppearance(
            selection: view.store.selected,
            currentPreview: nil,
            previousPreview: pageAppearance,
            selectedThemeAppearance: editorTheme,
            hasDraft: false
        ))
        XCTAssertEqual(controls.string("link"), "purple")
        XCTAssertEqual(controls.source("link"), selectedScope)
        XCTAssertEqual(
            PreferenceSampleView.selectedThemeID(selection: view.store.selected, resolvedAppearance: controls),
            secondID
        )
        XCTAssertEqual(view.store.saved.revision, second.settings.revision + 1)
    }

    func testNativeHostEditsBackgroundAndTextIndependentlyInAdaptiveAndPaletteModes() async throws {
        _ = NSApplication.shared
        let cases: [(mode: String, field: PreferenceEditor.EditableField)] = [
            ("adaptive", .background),
            ("adaptive", .text),
            ("palette", .background),
            ("palette", .text),
        ]

        for (mode, field) in cases {
            let db = try SampleDatabase()
            let originalBackground = "#202830"
            let originalText = "#e8eaed"
            _ = try db.commit(db.host, [
                "mode": .string(mode),
                "background": .string(originalBackground),
                "text": .string(originalText),
            ])
            let view = try await openSample(db)
            let host = NSHostingView(rootView: view)
            host.frame.size = host.fittingSize
            host.layoutSubtreeIfNeeded()
            let mounted = try await waitForSampleView(view, in: host)
            XCTAssertTrue(mounted)
            view.store.send(.scopeSelected(db.host))

            let changedColor = field == .background ? "#355a7c" : "#d08b4f"
            let appearanceBeforeEdit = try await view.render()
            view.stringBinding(field, appearanceBeforeEdit).wrappedValue = changedColor

            let appearance = try await view.render()
            XCTAssertEqual(appearance.string("mode"), mode, "\(mode) \(field.rawValue)")
            XCTAssertEqual(appearance.string(field.rawValue), changedColor, "\(mode) \(field.rawValue)")
            XCTAssertEqual(
                appearance.string(field == .background ? "text" : "background"),
                field == .background ? originalText : originalBackground,
                "editing \(field.rawValue) leaves the other color unchanged in \(mode) mode"
            )
            XCTAssertEqual(view.store.draft?.fields, [field: .string(changedColor)])

            let expectedBackground = field == .background ? "rgb(53, 90, 124)" : "rgb(32, 40, 48)"
            let expectedText = field == .text ? "rgb(208, 139, 79)" : "rgb(232, 234, 237)"
            let displayedBackground = try await view.sample.webView.callAsyncJavaScript(
                "return getComputedStyle(document.querySelector('article')).backgroundColor;",
                contentWorld: .page
            )
            let displayedText = try await view.sample.webView.callAsyncJavaScript(
                "return getComputedStyle(document.querySelector('article')).color;",
                contentWorld: .page
            )
            XCTAssertEqual(displayedBackground as? String, expectedBackground, "\(mode) \(field.rawValue)")
            XCTAssertEqual(displayedText as? String, expectedText, "\(mode) \(field.rawValue)")

            XCTAssertEqual(try db.settings().revision, 1, "preview edits remain drafts")
            XCTAssertEqual(
                try PreferenceStore.open(at: db.url).read(db.host).fields,
                [
                    "mode": .string(mode),
                    "background": .string(originalBackground),
                    "text": .string(originalText),
                ],
                "previewing \(field.rawValue) does not rewrite the saved host record"
            )
        }
    }

    func testReplacementEncodingPreservesCanonicalEquivalentRetiredIDs() async throws {
        _ = NSApplication.shared
        let db = try SampleDatabase()
        let composedID = "\u{00E9}"
        let decomposedID = "e\u{0301}"
        _ = try db.catalogWrite(ThemeCatalogOperation(
            operationID: UUID().uuidString,
            baseRevision: 0,
            themeID: composedID,
            action: .create(name: "Composed", appearance: [:])
        ))
        let second = try db.catalogWrite(ThemeCatalogOperation(
            operationID: UUID().uuidString,
            baseRevision: 1,
            themeID: decomposedID,
            action: .create(name: "Decomposed", appearance: [:])
        ))
        _ = try db.commit(db.host, ["theme": .string(composedID)])
        _ = try db.commit(db.page, ["theme": .string(decomposedID)])
        _ = try db.catalogWrite(ThemeCatalogOperation(
            operationID: UUID().uuidString,
            baseRevision: second.settings.revision + 2,
            themeID: composedID,
            action: .delete(replacement: .replace(with: "graphite"))
        ))
        _ = try db.catalogWrite(ThemeCatalogOperation(
            operationID: UUID().uuidString,
            baseRevision: second.settings.revision + 3,
            themeID: decomposedID,
            action: .delete(replacement: .replace(with: "ocean"))
        ))
        let saved = try db.settings()
        let sample = try OfflineSample(resolverBytes: ResolverFixtures.bundle())

        let hostResult = try await sample.appearance(
            address: "https://www.example.com/other",
            saved: saved,
            draft: nil
        )
        let pageResult = try await sample.appearance(
            address: "https://www.example.com/docs",
            saved: saved,
            draft: nil
        )

        XCTAssertEqual(hostResult.string("theme"), "graphite")
        XCTAssertEqual(pageResult.string("theme"), "ocean")
    }

    func testCanonicalIdentitiesSurviveSQLiteReopenAndMatchInWebKit() async throws {
        _ = NSApplication.shared
        let db = try SampleDatabase()
        let sample = try OfflineSample(resolverBytes: ResolverFixtures.bundle())
        let connection = try PreferenceStore.open(at: db.url)
        var accepted = 0
        var rejected = 0
        for vector in try ResolverFixtures.vectors() {
            let input = try XCTUnwrap(JSONSerialization.jsonObject(with: vector.input) as? [String: Any])
            guard input["op"] as? String == "identity" else {
                continue
            }

            let address = try XCTUnwrap(input["url"] as? String)
            let kind = try XCTUnwrap(input["kind"] as? String)
            let expected = try XCTUnwrap(JSONSerialization
                .jsonObject(with: Data(vector.expected.utf8)) as? [String: Any])
            if let errorCode = expected["error"] as? String {
                do {
                    _ = try await sample.identity(kind: kind, address: address)
                    XCTFail("Rejected identity reached the native editor: \(vector.name)")
                } catch let SampleContractError.resolver(reason) {
                    XCTAssertEqual(reason, errorCode, vector.name)
                }
                rejected += 1
                continue
            }
            let scope = try await sample.identity(kind: kind, address: address)
            XCTAssertEqual(try ResolverFixtures.json(JSONEncoder().encode(scope)), vector.expected, vector.name)
            let verifiedDomains: Set<PreferenceScope> = scope.kind == .domain ? [scope] : []
            let receipt = try db.commit(scope, ["link": .string("blue")], verifiedDomains: verifiedDomains)
            let reopened = try PreferenceStore.open(at: db.url, verifiedDomains: verifiedDomains).read(scope)
            XCTAssertEqual(reopened.revision, receipt.revision)
            XCTAssertEqual(reopened.incarnation, receipt.incarnation)
            XCTAssertEqual(reopened.fields, ["link": .string("blue")])
            let stored = try JSONSerialization.jsonObject(with: JSONEncoder().encode(reopened.scope))
            XCTAssertEqual(try ResolverFixtures.json(ResolverFixtures.encoded(stored)), vector.expected, vector.name)
            let query: [String: Any] = ["op": "matches", "scope": stored, "url": address]
            let result = try await sample.evaluate(ResolverFixtures.encoded(query))
            XCTAssertEqual(try ResolverFixtures.json(result), "true", vector.name)
            accepted += 1
        }
        XCTAssertGreaterThan(accepted, 0)
        XCTAssertGreaterThan(rejected, 0)
        XCTAssertEqual(try connection.read(.global).revision, accepted)
        print(
            "WKWebView resolver sha256=\(sample.resolverSHA256) SQLite identity round trips=\(accepted) rejected=\(rejected)"
        )
    }

    func testOrdinaryDomainAndRootDotRemainDistinctAcrossPersistenceAndMatching() async throws {
        _ = NSApplication.shared
        let db = try SampleDatabase()
        let sample = try OfflineSample(resolverBytes: ResolverFixtures.bundle())
        let plain = "https://paper.example.org/docs"
        let dotted = "https://paper.example.org./docs"
        for kind in ["domain", "host", "section", "page"] {
            let first = try await sample.identity(kind: kind, address: plain)
            let second = try await sample.identity(kind: kind, address: dotted)
            XCTAssertNotEqual(first, second, kind)
            XCTAssertEqual(first.host, kind == "domain" ? "example.org" : "paper.example.org")
            XCTAssertEqual(second.host, kind == "domain" ? "example.org." : "paper.example.org.")
            let verifiedDomains: Set<PreferenceScope> = first.kind == .domain ? [first, second] : []
            _ = try db.commit(first, ["link": .string("blue")], verifiedDomains: verifiedDomains)
            _ = try db.commit(second, ["link": .string("green")], verifiedDomains: verifiedDomains)
            let reopened = try PreferenceStore.open(at: db.url, verifiedDomains: verifiedDomains)
            for (scope, address, other, color) in [(first, plain, dotted, "blue"), (second, dotted, plain, "green")] {
                let row = try reopened.read(scope)
                XCTAssertEqual(row.fields, ["link": .string(color)], kind)
                let stored = try JSONSerialization.jsonObject(with: JSONEncoder().encode(row.scope))
                for (candidate, expected) in [(address, "true"), (other, "false")] {
                    let query: [String: Any] = ["op": "matches", "scope": stored, "url": candidate]
                    let result = try await sample.evaluate(ResolverFixtures.encoded(query))
                    XCTAssertEqual(try ResolverFixtures.json(result), expected, "\(kind) \(address) vs \(candidate)")
                }
            }
        }
        let witness = try await sample.identity(kind: "domain", address: plain)
        let store = try PreferenceStore.open(at: db.url, verifiedDomains: [witness])
        for suffix in ["co.uk", "github.io"] {
            do {
                _ = try await sample.identity(kind: "domain", address: "https://\(suffix)/docs")
                XCTFail("A suffix by itself cannot own a registrable-domain rule: \(suffix)")
            } catch let SampleContractError.resolver(reason) {
                XCTAssertEqual(reason, "domain-unavailable", suffix)
            }
            let forged = try PreferenceScope(kind: .domain, host: suffix, psl: witness.psl)
            let operation = db.command(
                target: PreferenceTarget(scope: forged, expected: nil),
                value: .string("red"),
                revision: 8,
                id: UUID()
            )
            XCTAssertThrowsError(try store.apply(operation)) {
                XCTAssertEqual($0 as? PreferenceStoreError, .unverifiedDomain, suffix)
            }
        }
        do {
            _ = try await sample.identity(kind: "domain", address: "https://paper.example.org../docs")
            XCTFail("Multiple terminal dots must not produce a domain witness")
        } catch let SampleContractError.resolver(reason) {
            XCTAssertEqual(reason, "invalid-address")
        }
        XCTAssertEqual(try PreferenceStore.open(at: db.url).read(.global).revision, 8)
    }

    func testUnavailableDiscardReadHidesSavedPreviewAndRetryKeepsTheNewDraft() async throws {
        _ = NSApplication.shared
        let db = try SampleDatabase()
        _ = try db.commit(db.host, ["link": .string("blue")])
        let view = try await openSample(db)
        view.store.send(.linkEdited(.string("yellow")))
        let host = NSHostingView(rootView: view)
        host.frame.size = host.fittingSize
        host.layoutSubtreeIfNeeded()
        let previewMounted = try await waitForSampleView(view, in: host)
        XCTAssertTrue(previewMounted)
        let draftPreview = try await view.render()
        XCTAssertEqual(draftPreview.string("link"), "yellow")

        _ = try db.commit(db.host, ["link": .string("red")])
        let files = FileManager.default
        let backup = db.directory.appendingPathComponent("saved.sqlite")
        try files.moveItem(at: db.url, to: backup)
        try files.createDirectory(at: db.url, withIntermediateDirectories: false)

        await view.store.send(.discardTapped(view.store.editGeneration)).finish()
        XCTAssertNil(view.store.draft)
        XCTAssertEqual(view.store.refresh, .failed)
        host.layoutSubtreeIfNeeded()
        XCTAssertFalse(view.sample.webView.isDescendant(of: host))
        do {
            _ = try await view.render()
            XCTFail("The cached blue link must stay hidden while saved settings are unavailable")
        } catch PreferenceEditor.ReadError.unavailable {}

        view.store.send(.linkEdited(.string("purple")))
        let nextDraft = try XCTUnwrap(view.store.draft)
        try files.removeItem(at: db.url)
        // Opening a missing database creates an empty one at revision zero.
        await view.store.send(.refreshTapped).finish()
        XCTAssertEqual(view.store.refresh, .failed)
        XCTAssertEqual(view.store.draft, nextDraft)
        try files.removeItem(at: db.url)
        try files.moveItem(at: backup, to: db.url)
        await view.store.send(.refreshTapped).finish()
        XCTAssertEqual(view.store.refresh, .ready)
        XCTAssertEqual(view.store.saved.revision, 2)
        XCTAssertEqual(view.store.draft, nextDraft)
        let retried = try await view.render()
        XCTAssertEqual(retried.string("link"), "purple")
        await view.store.send(.discardTapped(view.store.editGeneration)).finish()
        let saved = try await view.render()
        XCTAssertEqual(saved.string("link"), "red")
        XCTAssertEqual(try db.settings().revision, 2)
    }

    func testContentLossKeepsTheDraftAndTheNextRequestRebuildsTheSample() async throws {
        _ = NSApplication.shared
        let db = try SampleDatabase()
        let view = try await openSample(db)
        view.store.send(.linkEdited(.string("purple")))
        let preview = try await view.render()
        XCTAssertEqual(preview.string("link"), "purple")
        let oldView = view.sample.webView
        // Deliver the termination callback directly. Both evaluations use real WebKit processes.
        view.sample.webViewWebContentProcessDidTerminate(oldView)
        XCTAssertEqual(view.sample.readiness, .unavailable)
        XCTAssertEqual(view.store.draft?.fields[.link], .string("purple"))
        let recovered = try await view.render()
        XCTAssertFalse(oldView === view.sample.webView)
        XCTAssertEqual(view.sample.readiness, .ready)
        XCTAssertEqual(recovered, preview)
        XCTAssertEqual(try db.settings().revision, 0)
    }

    func testInvalidFunctionalColorFallsBackInWebKitWithoutRewritingTheSavedValue() async throws {
        _ = NSApplication.shared
        let db = try SampleDatabase()
        let invalid = "rgb(10 20 30 / nope)"
        _ = try db.commit(db.host, ["background": .string(invalid), "mode": .string("palette")])
        let view = try await openSample(db)

        let appearance = try await view.render()
        XCTAssertEqual(appearance.string("background"), invalid)
        XCTAssertEqual(appearance.renderedString("background"), "#202124")
        XCTAssertTrue(appearance.unsupportedColorFields.contains("background"))
        XCTAssertEqual(try PreferenceStore.open(at: db.url).read(db.host).fields["background"], .string(invalid))
        let rendered = try await view.sample.webView.callAsyncJavaScript(
            "return getComputedStyle(document.querySelector('article')).backgroundColor;",
            contentWorld: .page
        )
        XCTAssertEqual(rendered as? String, "rgb(32, 33, 36)")
    }

    func testContextualColorCandidateFallsBackWhileNamedCSSColorsRemainUsable() async throws {
        _ = NSApplication.shared
        let sample = try OfflineSample(resolverBytes: ResolverFixtures.bundle())
        let acceptedIndex = try await sample.firstAcceptedCSSColor(in: ["currentColor", "var(--missing)", "papayawhip"])
        XCTAssertEqual(acceptedIndex, 2)

        let db = try SampleDatabase()
        _ = try db.commit(db.host, ["background": .string("currentColor"), "mode": .string("palette")])
        let view = try await openSample(db)
        let appearance = try await view.render()

        XCTAssertEqual(appearance.string("background"), "currentColor")
        XCTAssertEqual(appearance.renderedString("background"), "#202124")
        XCTAssertTrue(appearance.unsupportedColorFields.contains("background"))
        XCTAssertEqual(try PreferenceStore.open(at: db.url).read(db.host).fields["background"], .string("currentColor"))
    }

    func testCommentDecoratedColorFallsBackWithoutRewritingTheSavedValue() async throws {
        _ = NSApplication.shared
        let sample = try OfflineSample(resolverBytes: ResolverFixtures.bundle())
        let acceptedIndex = try await sample.firstAcceptedCSSColor(in: ["papayawhip/**/", "papayawhip"])
        XCTAssertEqual(acceptedIndex, 1)

        let invalid = "papayawhip/**/"
        let db = try SampleDatabase()
        _ = try db.commit(db.host, ["background": .string(invalid), "mode": .string("palette")])
        let view = try await openSample(db)
        let appearance = try await view.render()

        XCTAssertEqual(appearance.string("background"), invalid)
        XCTAssertEqual(appearance.renderedString("background"), "#202124")
        XCTAssertTrue(appearance.unsupportedColorFields.contains("background"))
        XCTAssertEqual(try PreferenceStore.open(at: db.url).read(db.host).fields["background"], .string(invalid))
    }

    func testLegacyOutOfRangeAdjustmentUsesRenderFallbackWithoutChangingTheSavedValue() async throws {
        _ = NSApplication.shared
        let db = try SampleDatabase()
        _ = try db.commit(db.host, ["brightness": .number(250)])
        let view = try await openSample(db)

        let appearance = try await view.render()

        XCTAssertEqual(appearance.number("brightness", fallback: -1), 250)
        XCTAssertEqual(appearance.renderedNumber("brightness", fallback: -1), 100)
        XCTAssertTrue(appearance.unsupportedTransformFields.contains("brightness"))
        XCTAssertEqual(
            try PreferenceStore.open(at: db.url).read(db.host).fields["brightness"],
            .number(250)
        )
    }

    func testVeryLargeFiniteAdjustmentRendersWithoutChangingTheSavedValue() async throws {
        _ = NSApplication.shared
        let db = try SampleDatabase()
        let value = Double.greatestFiniteMagnitude
        _ = try db.commit(db.host, ["brightness": .number(value)])
        let view = try await openSample(db)
        let host = NSHostingView(rootView: view)
        host.frame.size = host.fittingSize
        host.layoutSubtreeIfNeeded()

        let mounted = try await waitForSampleView(view, in: host)
        XCTAssertTrue(mounted)
        XCTAssertEqual(PreferenceSampleView.adjustmentDisplayValue(value), String(value))
        XCTAssertEqual(
            try PreferenceStore.open(at: db.url).read(db.host).fields["brightness"],
            .number(value)
        )
    }

    func testSampleHostPreviewsRemovalAndDiscardsToAConcurrentWritersPageColor() async throws {
        _ = NSApplication.shared
        let db = try SampleDatabase()
        _ = try db.commit(db.host, ["link": .string("blue")])
        _ = try db.commit(db.page, ["link": .string("green")])
        let view = try await openSample(db)
        let host = NSHostingView(rootView: view)
        XCTAssertNil(host.window)
        XCTAssertGreaterThan(host.fittingSize.height, 0)
        view.store.send(.linkEdited(.string("yellow")))
        let narrower = try await view.render()
        XCTAssertEqual(narrower.string("link"), "green")
        XCTAssertEqual(narrower.source("link"), db.page)
        view.store.send(.scopeSelected(db.page))
        view.store.send(.linkEdited(.null))
        let inherited = try await view.render()
        XCTAssertEqual(inherited.string("link"), "blue")
        XCTAssertEqual(inherited.source("link"), db.host)
        let displayed = try await view.sample.webView.callAsyncJavaScript(
            "return getComputedStyle(document.querySelector('#sample-link')).color;",
            contentWorld: .page
        )
        XCTAssertEqual(displayed as? String, "rgb(0, 0, 255)")
        XCTAssertEqual(try db.settings().revision, 2)
        _ = try db.commit(db.page, ["link": .string("red")])
        await view.store.send(.discardTapped(view.store.editGeneration)).finish()
        let saved = try await view.render()
        XCTAssertEqual(saved.string("link"), "red")
        XCTAssertEqual(saved.source("link"), db.page)
        XCTAssertEqual(view.store.saved.revision, 3)
        let restored = try await view.sample.webView.callAsyncJavaScript(
            "return getComputedStyle(document.querySelector('#sample-link')).color;",
            contentWorld: .page
        )
        XCTAssertEqual(restored as? String, "rgb(255, 0, 0)")
        XCTAssertEqual(try db.settings().revision, 3)
    }
}
#endif
