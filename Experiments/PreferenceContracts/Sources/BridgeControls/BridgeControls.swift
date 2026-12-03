import Foundation
import PreferenceStore
import SafariServices
import SwiftUI

/// The four live controls exercise global link and background fields through fresh shared-store connections.
public enum BridgeControls {
    static func database(in group: String) throws -> URL {
        guard !group.isEmpty,
              let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)
        else {
            throw PreferenceStoreError.invalidOperation
        }

        return container.appendingPathComponent("preferences.sqlite")
    }

    static func writeCommand(link: String, revision: Int) -> [String: Any] {
        [
            "version": 1,
            "action": "edit",
            "operationID": UUID().uuidString,
            "baseRevision": revision,
            "target": ["scope": ["kind": "global"], "expected": "global"],
            "edits": ["link": link],
        ]
    }

    static func answer(_ message: [String: Any], database: URL) throws -> [String: Any] {
        let result: PreferenceSnapshot
        if message["action"] as? String == "read" {
            struct Read: Decodable { let version: Int }
            let request = try JSONDecoder().decode(Read.self, from: JSONSerialization.data(withJSONObject: message))
            guard request.version == 1, Set(message.keys) == ["version", "action"] else {
                throw PreferenceStoreError.invalidOperation
            }

            result = try PreferenceStore.open(at: database).read(.global)
        } else {
            let data = try JSONSerialization.data(withJSONObject: message)
            let command = try JSONDecoder().decode(PreferenceOperation.self, from: data)
            guard command.target.scope == .global, command.action == .edit,
                  Set(command.edits.keys).isSubset(of: ["link", "background"])
            else {
                throw PreferenceStoreError.invalidOperation
            }

            result = try PreferenceStore.open(at: database).apply(command)
        }
        let data = try JSONEncoder().encode(result)
        guard let reply = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw PreferenceStoreError.invalidOperation
        }

        return reply
    }

    /// Call from the packaged Safari web extension handler's beginRequest(with:) method.
    public static func respond(to context: NSExtensionContext, group: String) {
        let item = response(to: context.inputItems) { try database(in: group) }
        context.completeRequest(returningItems: [item])
    }

    /// The handler opens the container only after receiving a native message.
    static func response(to input: [Any], databaseURL: () throws -> URL) -> NSExtensionItem {
        let reply: [String: Any]
        do {
            guard let item = input.first as? NSExtensionItem,
                  let request = item.userInfo?[SFExtensionMessageKey] as? [String: Any]
            else {
                throw PreferenceStoreError.invalidOperation
            }

            reply = try answer(request, database: databaseURL())
        } catch {
            reply = ["version": 1, "error": (error as? PreferenceStoreError)?.code ?? "invalidRequest"]
        }
        let item = NSExtensionItem()
        item.userInfo = [SFExtensionMessageKey: reply]
        return item
    }
}

/// A native control surface for reading the shared revision and committing one identifiable value.
public struct BridgeControlView: View {
    let group: String
    @State
    private var link = ""
    @State
    private var revision: Int?
    @State
    private var status = ""

    /// Supply the App Group present in both signed targets' entitlements.
    public init(group: String) {
        self.group = group
    }

    /// A read reveals the current revision and enables a subsequent explicit write.
    public var body: some View {
        VStack(alignment: .leading) {
            TextField("Global link value", text: $link)
            Button("Read global setting") { run(["version": 1, "action": "read"]) }
            Button("Write global setting") {
                if let revision {
                    run(BridgeControls.writeCommand(link: link, revision: revision))
                }
            }.disabled(revision == nil || link.isEmpty)
            Text(status).textSelection(.enabled)
        }.padding()
    }

    private func run(_ request: [String: Any]) {
        do {
            let data = try BridgeControls.answer(request, database: BridgeControls.database(in: group))
            revision = data["revision"] as? Int
            status = try String(
                decoding: JSONSerialization.data(withJSONObject: data, options: [.sortedKeys]),
                as: UTF8.self
            )
        } catch {
            revision = nil
            status = (error as? PreferenceStoreError)?.code ?? "Shared store unavailable"
        }
    }
}
