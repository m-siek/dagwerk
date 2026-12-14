//
//  Wishlist.swift
//  Checklists
//

import Foundation
import CoreData

enum WishlistStatus: String, CaseIterable, Identifiable {
    case open
    case fulfilled
    case declined

    var id: String { rawValue }
    var localizationKey: String { "wishlist.status.\(rawValue)" }
}

extension WishlistRequest {
    var status: WishlistStatus {
        get { WishlistStatus(rawValue: statusCode ?? "") ?? .open }
        set { statusCode = newValue.rawValue }
    }

    var voteList: [WishlistVote] {
        (votes as? Set<WishlistVote>)?.sorted {
            ($0.votedAt ?? .distantPast) < ($1.votedAt ?? .distantPast)
        } ?? []
    }

    var voteCount: Int { (votes as? Set<WishlistVote>)?.count ?? 0 }

    /// When a customer first asked, which is when the row was written.
    var firstRequestedAt: Date { createdAt ?? .distantPast }

    /// Every vote is another customer asking for the same thing, so the newest
    /// vote is the last time this was requested. A row carries its own first
    /// vote, so the fallback only covers a request whose votes were deleted.
    var lastRequestedAt: Date {
        voteList.compactMap(\.votedAt).max() ?? firstRequestedAt
    }

    /// One row per vote rather than a counter on the request: CloudKit resolves
    /// a conflicting write by taking the last one, so two people voting at the
    /// same moment on different devices would silently lose a vote.
    @discardableResult
    func addVote(at date: Date = Date()) -> WishlistVote? {
        guard let context = managedObjectContext else { return nil }
        let vote = WishlistVote(context: context)
        vote.id = UUID()
        vote.votedAt = date
        vote.request = self
        return vote
    }

    func close(as status: WishlistStatus, at date: Date = Date()) {
        self.status = status
        closedAt = date
    }

    static func make(topic: String, in context: NSManagedObjectContext,
                     at date: Date = Date()) -> WishlistRequest {
        let request = WishlistRequest(context: context)
        request.id = UUID()
        request.topic = topic
        request.createdAt = date
        request.status = .open
        // Writing the wish down is itself the first request, so it starts at one
        // vote — "vote" then means a second customer asked for the same thing.
        request.addVote(at: date)
        return request
    }
}
