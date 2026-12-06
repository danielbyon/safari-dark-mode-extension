import Foundation

/// Describes whether access expires at a verified date or has no scheduled expiry.
public enum AccessEvidenceValidity: Equatable, Sendable, Encodable {
    /// Access expires at the supplied Unix-epoch timestamp in milliseconds.
    case finite(validUntilMilliseconds: Double)

    /// Access has no scheduled expiry and remains subject to revocation.
    case nonExpiring

    private enum CodingKeys: String, CodingKey {
        case kind
        case validUntil
    }

    private enum Kind: String, Encodable {
        case finite
        case nonExpiring
    }

    /// Encodes finite access with a deadline and non-expiring access without one.
    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case let .finite(validUntilMilliseconds):
            guard validUntilMilliseconds.isFinite else {
                throw EncodingError.invalidValue(
                    validUntilMilliseconds,
                    .init(codingPath: encoder.codingPath, debugDescription: "A finite access boundary must be finite.")
                )
            }

            try container.encode(Kind.finite, forKey: .kind)
            try container.encode(validUntilMilliseconds, forKey: .validUntil)
        case .nonExpiring:
            try container.encode(Kind.nonExpiring, forKey: .kind)
        }
    }
}

/// Carries the validity attached to a verified purchase.
public struct NativeAccessEvidence: Equatable, Sendable, Encodable {
    /// The validity attached to this verified purchase.
    public let validity: AccessEvidenceValidity

    /// Creates evidence with the supplied validity.
    public init(validity: AccessEvidenceValidity) {
        self.validity = validity
    }
}

/// Encodes the current native access state for the browser boundary.
public struct NativeAccessResult: Equatable, Sendable, Encodable {
    /// The current version of the native access wire format.
    public static let currentWireVersion = 3

    /// The wire format version used by this reply.
    public let version: Int

    /// The identifier of the StoreKit read that produced this reply.
    public let requestID: String

    /// The monotonically increasing revision assigned to this reply.
    public let revision: UInt64

    /// The current result of the StoreKit access check.
    public let status: EntitlementStatus

    /// Verified purchase evidence for valid access; nil for every other status.
    public let evidence: NativeAccessEvidence?

    /// Creates a reply from the current StoreKit-derived access state.
    ///
    /// Returns nil when a valid state lacks a usable boundary or active transaction.
    public init?(requestID: UUID, revision: UInt64, state: AccessState) {
        let wireEvidence: NativeAccessEvidence?
        if state.status == .valid {
            guard let boundary = state.boundary else {
                return nil
            }

            switch boundary {
            case let .finite(date):
                let milliseconds = date.timeIntervalSince1970 * 1_000
                guard milliseconds.isFinite else {
                    return nil
                }

                wireEvidence = NativeAccessEvidence(validity: .finite(validUntilMilliseconds: milliseconds))
            case .nonExpiring:
                guard state.activeRoutes.contains(.permanent),
                      !state.activeTransactionIDs.isEmpty else {
                    return nil
                }

                wireEvidence = NativeAccessEvidence(validity: .nonExpiring)
            }
        } else {
            wireEvidence = nil
        }

        version = Self.currentWireVersion
        self.requestID = requestID.uuidString.lowercased()
        self.revision = revision
        status = state.status
        evidence = wireEvidence
    }
}
