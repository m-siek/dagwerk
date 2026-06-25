//
//  VendorCertificateStatus.swift
//  Checklists
//

import Foundation

/// Describes whether a Vendor's certificate situation is good enough to
/// allow placing an order. The order surface gates the create button on
/// `.ok`; everything else surfaces a specific reason.
enum VendorCertificateStatus: Equatable {
    /// At least one certificate is on file with a future expiry date that
    /// is more than the warning window away.
    case ok

    /// No certificate uploaded for the vendor at all.
    case missing

    /// Certificate(s) are uploaded but none has an expiry date set.
    case missingExpiry

    /// All available certificates are expired or will expire within the
    /// warning window. `latestExpiry` is the freshest known expiry, used
    /// in the user message.
    case expired(latestExpiry: Date?)

    var blocksOrder: Bool {
        switch self {
        case .ok:                                return false
        case .missing, .missingExpiry, .expired: return true
        }
    }
}

enum VendorCertificateEvaluator {

    /// Days *before* the expiry date that we still treat as "expired" for
    /// ordering purposes. The user's spec: "in the past or within next week".
    static let warningWindowDays: Int = 7

    static func evaluate(vendor: Vendor,
                         now: Date = Date(),
                         calendar: Calendar = .current) -> VendorCertificateStatus {
        // Per-vendor opt-out: when the admin has disabled the requirement,
        // the cert state is irrelevant for ordering purposes.
        if !vendor.bioCertificateRequired { return .ok }
        let certs = (vendor.certificates as? Set<VendorCertificate>) ?? []
        guard !certs.isEmpty else { return .missing }

        let withExpiry = certs.compactMap { $0.expiryDate }
        guard !withExpiry.isEmpty else { return .missingExpiry }

        let cutoff = calendar.date(byAdding: .day,
                                   value: warningWindowDays,
                                   to: now) ?? now
        if withExpiry.contains(where: { $0 > cutoff }) {
            return .ok
        }
        return .expired(latestExpiry: withExpiry.max())
    }
}
