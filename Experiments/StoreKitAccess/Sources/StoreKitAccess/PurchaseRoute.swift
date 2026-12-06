import Foundation

/// The three purchase routes supported by the feasibility experiment.
public enum PurchaseRoute: String, CaseIterable, Codable, Sendable {
    /// The annual subscription without Family Sharing.
    case individualAnnual

    /// The annual subscription with Family Sharing.
    case familyAnnual

    /// The one-time permanent access product.
    case permanent

    /// The local StoreKit identifiers used by this experiment.
    public var productID: String {
        switch self {
        case .individualAnnual:
            "com.example.safaridarkmode.individual.annual"
        case .familyAnnual:
            "com.example.safaridarkmode.family.annual"
        case .permanent:
            "com.example.safaridarkmode.permanent"
        }
    }

    init?(productID: String) {
        guard let route = Self.allCases.first(where: { $0.productID == productID }) else {
            return nil
        }

        self = route
    }

    var isSubscription: Bool {
        self != .permanent
    }
}

/// StoreKit ownership distinguishes a purchase from an entitlement shared by a family member.
public enum TransactionOwnership: String, Codable, Sendable {
    /// The customer purchased this transaction directly.
    case purchased

    /// A family member receives access through Family Sharing.
    case familyShared
}

/// The result consumers can use when deciding whether access-dependent rendering is allowed.
public enum EntitlementStatus: String, Codable, Sendable {
    /// At least one verified route currently grants access.
    case valid

    /// StoreKit completed a read and found no active route.
    case inactive

    /// The current StoreKit result cannot establish whether access is active.
    case unknown

    /// A StoreKit refresh is in progress.
    case refreshing
}

/// A finite StoreKit boundary or a verified permanent entitlement with no expiry.
public enum AccessBoundary: Equatable, Sendable {
    /// The latest verified expiration date for an active subscription.
    case finite(Date)

    /// No scheduled expiration; a verified revocation can still end access.
    case nonExpiring
}

/// A point-in-time view of all currently usable StoreKit entitlements.
public struct AccessState: Equatable, Sendable {
    /// Whether access is valid, inactive, unknown, or being refreshed.
    public let status: EntitlementStatus

    /// Transaction identifiers for currently active verified routes.
    public let activeTransactionIDs: Set<String>

    /// Active transaction identifiers whose ownership comes from Family Sharing.
    public let familySharedTransactionIDs: Set<String>

    /// Product routes that currently grant access.
    public let activeRoutes: Set<PurchaseRoute>

    /// The effective boundary for active access, including permanent access without expiry.
    public let boundary: AccessBoundary?

    /// Whether the state contains at least one usable purchase route.
    public var hasAccess: Bool {
        status == .valid
    }
}

enum PurchaseOfferPolicy {
    /// Prevents duplicate, shared, or non-consumable access from being offered as a new purchase.
    static func allows(_ route: PurchaseRoute, given access: AccessState) -> Bool {
        guard access.status == .inactive || access.status == .valid else {
            return false
        }
        guard !access.activeRoutes.contains(.permanent),
              access.familySharedTransactionIDs.isEmpty,
              !access.activeRoutes.contains(route) else {
            return false
        }

        return true
    }
}

/// A transaction that has passed StoreKit verification and maps to a supported product route.
struct VerifiedEntitlement: Codable, Equatable, Sendable {
    let transactionID: String
    let originalTransactionID: String
    let productID: String
    let route: PurchaseRoute
    let ownership: TransactionOwnership
    let expirationDate: Date?
    let gracePeriodExpirationDate: Date?

    init(
        transactionID: String,
        productID: String,
        route: PurchaseRoute,
        ownership: TransactionOwnership,
        expirationDate: Date?,
        gracePeriodExpirationDate: Date?,
        originalTransactionID: String? = nil
    ) {
        self.transactionID = transactionID
        self.originalTransactionID = originalTransactionID ?? transactionID
        self.productID = productID
        self.route = route
        self.ownership = ownership
        self.expirationDate = expirationDate
        self.gracePeriodExpirationDate = gracePeriodExpirationDate
    }

    /// Checks the original transaction expiry or the verified StoreKit grace-period expiry.
    func isValid(at date: Date) -> Bool {
        guard route.isSubscription else {
            return true
        }

        if let gracePeriodExpirationDate, date < gracePeriodExpirationDate {
            return true
        }
        guard let expirationDate else {
            return false
        }

        return date < expirationDate
    }

    func effectiveBoundary(at date: Date) -> AccessBoundary? {
        guard route.isSubscription else {
            return .nonExpiring
        }

        if let gracePeriodExpirationDate, date < gracePeriodExpirationDate {
            return .finite(gracePeriodExpirationDate)
        }
        guard let expirationDate, date < expirationDate else {
            return nil
        }

        return .finite(expirationDate)
    }

    /// Rejects product, ownership, and date combinations that cannot represent this catalog.
    var isWellFormed: Bool {
        guard !transactionID.isEmpty,
              !originalTransactionID.isEmpty,
              productID == route.productID else {
            return false
        }

        if ownership == .familyShared && route == .individualAnnual {
            return false
        }

        if route == .permanent {
            return expirationDate == nil && gracePeriodExpirationDate == nil
        }

        guard let expirationDate, expirationDate.timeIntervalSince1970.isFinite else {
            return false
        }

        if let gracePeriodExpirationDate {
            return gracePeriodExpirationDate.timeIntervalSince1970
                .isFinite && gracePeriodExpirationDate >= expirationDate
        }
        return true
    }
}

enum RefreshObservation: Sendable {
    case complete([VerifiedEntitlement])
    case incomplete([VerifiedEntitlement])
    case unavailable
}

struct RefreshTicket: Equatable, Sendable {
    let attemptGeneration: UInt64
    let contextGeneration: UInt64
    let baselineRevision: UInt64
}

enum ApplyDisposition: Equatable, Sendable {
    case applied
    case ignoredRetiredContext
    /// A newer StoreKit read completed before this result.
    case ignoredSupersededAttempt
}

enum LedgerError: Error, Equatable {
    case invalidSnapshot
    case unsupportedSchema(Int)
    case revisionExhausted
    case contextGenerationExhausted
    case malformedEntitlement
}
