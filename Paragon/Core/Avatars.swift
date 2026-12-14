import Foundation
import Observation
import Supabase

/// A new profile picture shows at once (owner, 2026-12-10: "anytime we upload someone's profile picture, it
/// immediately updates in Paragon"), the desktop's lib/profilePictures.ts. Any change of
/// users.profile_picture_url adds a `paragon.avatar_changes` row (paragon 20261210180000); one Realtime
/// subscription hears it, every face of that person (by member id, or by the picture it was drawn with) swaps to
/// the new one, and the team list is read again. One event per change, nothing polled.
@Observable
@MainActor
final class Avatars {
    static let shared = Avatars()

    private(set) var byMember: [String: String?] = [:]
    private(set) var byOldUrl: [String: String?] = [:]

    @ObservationIgnored private var channel: RealtimeChannelV2?
    @ObservationIgnored private var listen: Task<Void, Never>?

    /// The picture to draw now for a face drawn with `url` (and `memberId`, when known).
    func live(_ url: String?, memberId: String? = nil) -> String? {
        if let m = memberId, let hit = byMember[m] { return hit }
        if let u = url?.trimmingCharacters(in: .whitespaces), !u.isEmpty, let hit = byOldUrl[u] { return hit }
        return url
    }

    func start() {
        guard channel == nil, !Demo.on else { return }
        let ch = Supa.client.channel("paragon-avatars")
        channel = ch
        let inserts = ch.postgresChange(InsertAction.self, schema: "paragon", table: "avatar_changes")
        listen = Task { [weak self] in
            for await action in inserts {
                guard let self else { return }
                self.heard(action.record)
            }
        }
        Task { try? await ch.subscribeWithError() }
    }

    func stop() {
        listen?.cancel(); listen = nil
        if let ch = channel { Task { await ch.unsubscribe() } }
        channel = nil
    }

    private func heard(_ r: [String: AnyJSON]) {
        let new = r["new_url"]?.stringValue.flatMap { $0.isEmpty ? nil : $0 }
        if let m = r["member_id"]?.stringValue, !m.isEmpty { byMember[m] = .some(new) }
        if let old = r["old_url"]?.stringValue?.trimmingCharacters(in: .whitespaces), !old.isEmpty { byOldUrl[old] = .some(new) }
        Task { await TeamStore.shared.load() }
        TeamFaces.shared.load(force: true)
    }
}
