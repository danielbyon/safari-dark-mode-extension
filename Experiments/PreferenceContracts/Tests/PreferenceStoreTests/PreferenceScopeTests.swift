import Foundation
import PreferenceStore
import XCTest

final class PreferenceScopeTests: XCTestCase {
    /// Object members may appear in any order. Explicit nulls and every member name still have to match.
    private func sortedJSON(_ bytes: Data) throws -> Data {
        try JSONSerialization.data(withJSONObject: JSONSerialization.jsonObject(with: bytes), options: .sortedKeys)
    }

    func testCanonicalSiteIdentitiesRoundTripAndSelectIndependentRecords() throws {
        let fixture = try StoreFixture()
        let identities = [
            #"{"kind":"domain","host":"example.co.uk","psl":"tldts-7.6.4"}"#,
            #"{"kind":"domain","host":"alice.github.io","psl":"tldts-7.6.4"}"#,
            #"{"kind":"host","host":"alice.github.io"}"#,
            #"{"kind":"host","host":"alice.github.io."}"#,
            #"{"kind":"host","host":"localhost"}"#,
            #"{"kind":"host","host":"127.0.0.1"}"#,
            #"{"kind":"host","host":"127.0.0.1."}"#,
            #"{"kind":"host","host":"[2001:db8::1]"}"#,
            #"{"kind":"host","host":"[::ffff:c000:201]"}"#,
            #"{"kind":"host","host":"xn--bcher-kva.de"}"#,
            #"{"kind":"theme","themeID":"Violet"}"#,
            #"{"kind":"theme","themeID":"violet"}"#,
            #"{"kind":"page","host":"example.com","path":"/docs"}"#,
            #"{"kind":"section","host":"example.com","path":"/docs"}"#,
            #"{"kind":"section","host":"example.com","path":"/docs/"}"#,
            #"{"kind":"page","host":"example.com","path":"/Docs//a%2Fb"}"#,
            #"{"kind":"page","host":"example.com","path":"/Docs//a%2fb"}"#,
            #"{"kind":"page","host":"example.com","path":"/docs//a%2Fb"}"#,
            #"{"kind":"page","host":"example.com","path":"/Docs/a%2Fb"}"#,
        ]
        let verified = try identities.map(decodeScope).filter { $0.kind == .domain }
        let store = try PreferenceStore.open(at: fixture.url, verifiedDomains: Set(verified))
        for (index, json) in identities.enumerated() {
            let scope = try decodeScope(json)
            let receipt = try store.apply(operation(["brightness": .number(Double(index))], at: scope, expected: nil))
            let encoded = try JSONEncoder().encode(receipt.scope)
            XCTAssertEqual(try sortedJSON(encoded), try sortedJSON(Data(json.utf8)))
        }
        for (index, json) in identities.enumerated() {
            let read = try store.read(decodeScope(json))
            XCTAssertEqual(read.fields, ["brightness": .number(Double(index))], json)
            XCTAssertEqual(read.revision, identities.count)
        }
    }

    func testUnrecognizedOrNoncanonicalIdentityIsRejectedWithoutBroadening() throws {
        for json in [
            #"{"kind":"host","host":"EXAMPLE.com"}"#,
            #"{"kind":"host","host":"example.com.."}"#,
            #"{"kind":"host","host":"example.com:443"}"#,
            #"{"kind":"host","host":"bücher.de"}"#,
            #"{"kind":"host","host":"0177.0.0.1"}"#,
            #"{"kind":"host","host":"127.0.0.1.."}"#,
            #"{"kind":"host","host":"[::ffff:192.0.2.1]"}"#,
            #"{"kind":"host","host":"0x7f000001."}"#,
            #"{"kind":"host","host":"[0:0:0:0:0:0:0:1]"}"#,
            #"{"kind":"host","host":"a..example.com"}"#,
            #"{"kind":"host","host":"example.com","path":null}"#,
            #"{"kind":"section","host":"example.com"}"#,
            #"{"kind":"page","host":"example.com","path":"docs"}"#,
            #"{"kind":"page","host":"example.com","path":"/a?track=1"}"#,
            #"{"kind":"page","host":"example.com","path":"/a#fragment"}"#,
            #"{"kind":"page","host":"example.com","path":"/a/%2e%2E/b"}"#,
            #"{"kind":"page","host":"example.com","path":"/broken%2"}"#,
            #"{"kind":"page","host":"example.com","path":"/a\\b"}"#,
            #"{"kind":"global","host":null}"#,
            #"{"kind":"device","themeID":"Ocean"}"#,
            #"{"kind":"domain","host":"example.com"}"#,
            #"{"kind":"domain","host":"example.com","psl":"future"}"#,
            #"{"kind":"domain","host":"localhost","psl":"tldts-7.6.4"}"#,
            #"{"kind":"domain","host":"example.com..","psl":"tldts-7.6.4"}"#,
            #"{"kind":"domain","host":"127.0.0.1","psl":"tldts-7.6.4"}"#,
            #"{"kind":"domain","host":"127.0.0.1.","psl":"tldts-7.6.4"}"#,
            #"{"kind":"theme","themeID":""}"#,
            #"{"kind":"wholeSite"}"#,
            #"{"kind":"global","futureScope":"x"}"#,
        ] {
            XCTAssertThrowsError(try decodeScope(json), json)
        }
    }

    func testIndependentDomainVerdictsBindTheWholeKeyIncludingTheTerminalDot() throws {
        let fixture = try StoreFixture()
        let undotted = try decodeScope(#"{"kind":"domain","host":"notebook-palette.org","psl":"tldts-7.6.4"}"#)
        let dotted = try decodeScope(#"{"kind":"domain","host":"notebook-palette.org.","psl":"tldts-7.6.4"}"#)
        let editor = try PreferenceStore.open(at: fixture.url, verifiedDomains: [undotted])
        try assertStoreError(.unverifiedDomain, editor.read(dotted))
        let dottedEdit = operation(["link": .string("blue")], at: dotted, expected: nil)
        try assertStoreError(.unverifiedDomain, editor.apply(dottedEdit))
        for name in ["co.uk", "github.io", "sub.alice.github.io"] {
            let unverified = try PreferenceScope(kind: .domain, host: name, psl: "tldts-7.6.4")
            try assertStoreError(
                .unverifiedDomain,
                editor.apply(operation(["link": .null], at: unverified, expected: nil))
            )
        }
        let first = try editor.apply(operation(["link": .string("red")], at: undotted, expected: nil))
        let verifiedBoth = try PreferenceStore.open(at: fixture.url, verifiedDomains: [undotted, dotted])
        let second = try verifiedBoth.apply(dottedEdit)
        XCTAssertEqual(first.scope, undotted)
        XCTAssertEqual(second.scope, dotted)
        XCTAssertNotEqual(first.incarnation, second.incarnation)
        XCTAssertEqual(try verifiedBoth.read(undotted).fields, ["link": .string("red")])
        XCTAssertEqual(try verifiedBoth.read(dotted).fields, ["link": .string("blue")])
        // A lost acknowledgement can be recovered without admitting a new domain operation.
        let withoutVerdict = try PreferenceStore.open(at: fixture.url)
        XCTAssertEqual(try withoutVerdict.apply(dottedEdit), second)
        try assertStoreError(.unverifiedDomain, withoutVerdict.read(undotted))
    }

    func testThemeIdentifiersKeepDistinctUnicodeSpellingsInSwiftAndInSQLite() throws {
        let fixture = try StoreFixture()
        let store = try PreferenceStore.open(at: fixture.url)
        let composed = try PreferenceScope(kind: .theme, themeID: "caf\u{e9}")
        let decomposed = try PreferenceScope(kind: .theme, themeID: "cafe\u{301}")
        XCTAssertEqual(Set([composed, decomposed]).count, 2)
        _ = try store.apply(operation(["link": .string("red")], at: composed, expected: nil))
        _ = try store.apply(operation(["link": .string("blue")], at: decomposed, expected: nil))
        XCTAssertEqual(try store.read(composed).fields, ["link": .string("red")])
        XCTAssertEqual(try store.read(decomposed).fields, ["link": .string("blue")])
    }

    func testThemeReferenceRejectsTheSameEmbeddedNULAsANamedThemeKey() throws {
        let fixture = try StoreFixture()
        let store = try PreferenceStore.open(at: fixture.url)
        let invalidID = "forest\u{0}night"
        XCTAssertThrowsError(try PreferenceScope(kind: .theme, themeID: invalidID))
        let rejected = operation(["theme": .string(invalidID), "link": .string("green")])
        try assertStoreError(.invalidOperation, store.apply(rejected))
        XCTAssertEqual(try store.read(.global).revision, 0)
        XCTAssertEqual(try HistoricalDatabase(fixture.url).integer("SELECT count(*) FROM receipts"), 0)

        let validID = " forêt "
        let key = try PreferenceScope(kind: .theme, themeID: validID)
        let accepted = try store.apply(operation(["theme": .string(validID)], id: rejected.operationID))
        XCTAssertEqual(key.themeID, validID)
        XCTAssertEqual(accepted.fields, ["theme": .string(validID)])
    }

    func testECMAScriptWhitespaceCannotNameAThemeOrSupplyAColor() throws {
        let fixture = try StoreFixture()
        let store = try PreferenceStore.open(at: fixture.url)
        let blank = [
            "\u{FEFF}",
            "\t\n\u{B}\u{C}\r",
            " \u{00A0}\u{1680}",
            "\u{2000}\u{2001}\u{2002}\u{2003}\u{2004}",
            "\u{2005}\u{2006}\u{2007}\u{2008}\u{2009}\u{200A}",
            "\u{2028}\u{2029}\u{202F}\u{205F}\u{3000}",
        ]
        for text in blank {
            XCTAssertThrowsError(try PreferenceScope(kind: .theme, themeID: text))
            for field in ["theme", "background", "text", "link"] {
                try assertStoreError(.invalidOperation, store.apply(operation([field: .string(text)])))
            }
        }
        XCTAssertEqual(try store.read(.global).revision, 0)
        XCTAssertEqual(try HistoricalDatabase(fixture.url).integer("SELECT count(*) FROM receipts"), 0)
    }

    func testNextLineIsContentAndOriginalThemeAndColorBytesSurviveReopen() throws {
        let fixture = try StoreFixture()
        let store = try PreferenceStore.open(at: fixture.url)
        let nextLine = "\u{0085}"
        let padded = "\u{FEFF}" + nextLine + "\u{2028}"
        let key = try PreferenceScope(kind: .theme, themeID: nextLine)
        _ = try store.apply(operation(["link": .string(padded)], at: key, expected: nil))
        _ = try store.apply(operation([
            "theme": .string(nextLine),
            "background": .string(nextLine),
            "text": .string(padded),
            "link": .string("\u{0}"),
        ]))
        let reopened = try PreferenceStore.open(at: fixture.url)
        let theme = try reopened.read(key)
        XCTAssertEqual(theme.scope.themeID.map { Data($0.utf8) }, Data(nextLine.utf8))
        XCTAssertEqual(theme.fields["link"], .string(padded))
        let fields = try reopened.read(.global).fields
        for (field, expected) in [("theme", nextLine), ("background", nextLine), ("text", padded), ("link", "\u{0}")] {
            guard case let .string(value) = fields[field] else {
                XCTFail("Missing stored \(field)")
                continue
            }

            XCTAssertEqual(Data(value.utf8), Data(expected.utf8), field)
        }
    }

    func testWireRequiresExplicitPreconditionActionAndEditsAndRejectsUnknownMembers() throws {
        let wire = #"{"version":1,"operationID":"189A1661-9B58-44CA-8034-294F139CF9E6","baseRevision":0,"#
            + #""target":{"scope":{"kind":"host","host":"example.com"},"expected":null},"action":"edit","edits":{"link":null}}"#
        let data = Data(wire.utf8)
        let decoded = try JSONDecoder().decode(PreferenceOperation.self, from: data)
        let encoded = try JSONEncoder().encode(decoded)
        XCTAssertEqual(try sortedJSON(encoded), try sortedJSON(data))
        let changes = [
            (#","expected":null"#, ""),
            (#","action":"edit""#, ""),
            (#","edits":{"link":null}"#, ""),
            (#""action":"edit""#, #""action":"update""#),
            (#""link":null"#, #""link":{"red":1}"#),
            (#""version":1"#, #""version":1,"newMeaning":true"#),
            (#""expected":null"#, #""expected":null,"futurePrecondition":false"#),
        ]
        for (original, changed) in changes {
            XCTAssertThrowsError(try JSONDecoder().decode(
                PreferenceOperation.self,
                from:
                Data(wire.replacingOccurrences(of: original, with: changed).utf8)
            ), original)
        }
    }

    func testOnlyFieldsOwnedByTheScopeAndTheirSupportedTypesCanBeSaved() throws {
        let fixture = try StoreFixture()
        let store = try PreferenceStore.open(at: fixture.url)
        let theme = try decodeScope(#"{"kind":"theme","themeID":"Ocean"}"#)
        let host = try decodeScope(#"{"kind":"host","host":"example.com"}"#)
        for invalid in [
            operation(["unknown": .null]),
            operation(["theme": .number(1)]),
            operation(["link": .bool(false)]),
            operation(["brightness": .string("80")]),
            operation(["link": .string("  ")]),
            operation(["paused": .bool(true)]),
            operation([:]),
            operation(["link": .string("red")], action: .delete),
            operation([:], action: .delete),
            operation([:], at: host, expected: nil, action: .delete),
            operation(["link": .string("blue")], at: .device, expected: "device"),
            operation(["theme": .string("Ocean")], at: theme, expected: nil),
            operation(["paused": .bool(true)], at: host, expected: nil),
            operation(["activation": .string("schedule")], at: host, expected: nil),
            operation(["useMyTheme": .null]),
            operation(["mode": .string("dark")]),
            operation(["link": .string("red")], id: "invalid"),
            operation(["link": .null], base: -1),
            operation(["link": .null], version: 2),
        ] {
            XCTAssertThrowsError(try store.apply(invalid))
        }
        XCTAssertEqual(try store.read(.global).revision, 0)
        XCTAssertNil(try store.read(host).incarnation)
        let pause = try store.apply(operation(["paused": .bool(true)], at: .device, expected: "device"))
        XCTAssertEqual(pause.fields, ["paused": .bool(true)])
        XCTAssertEqual(try store.read(.global).fields, [:])
    }

    func testNamedThemeEditsLeaveBuiltInsIntactAndSiteActivationCannotCreateASchedule() throws {
        let fixture = try StoreFixture()
        let store = try PreferenceStore.open(at: fixture.url)
        for id in ["graphite", "ocean"] {
            let builtIn = try PreferenceScope(kind: .theme, themeID: id)
            try assertStoreError(
                .invalidOperation,
                store.apply(operation(["link": .string("purple")], at: builtIn, expected: nil))
            )
            try assertStoreError(
                .invalidOperation,
                store.apply(operation([:], at: builtIn, expected: id, action: .delete))
            )
        }
        let custom = try PreferenceScope(kind: .theme, themeID: "fern")
        let appearance: [String: PreferenceValue] = [
            "mode": .string("palette"),
            "background": .string("#183020"),
            "text": .string("white"),
            "contrast": .number(105),
            "saturation": .number(91),
            "warmth": .number(2),
            "imageDimming": .number(16),
        ]
        XCTAssertEqual(try store.apply(operation(appearance, at: custom, expected: nil)).fields, appearance)
        let site = try PreferenceScope(kind: .host, host: "example.com")
        let policy: [String: PreferenceValue] = ["activation": .string("follow-system"), "useMyTheme": .bool(true)]
        XCTAssertEqual(try store.apply(operation(policy, at: site, expected: nil)).fields, policy)
        let device = try store.apply(operation(["activation": .string("schedule")], at: .device, expected: "device"))
        XCTAssertEqual(device.fields, ["activation": .string("schedule")])
    }
}
