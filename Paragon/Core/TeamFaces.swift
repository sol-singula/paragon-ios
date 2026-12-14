import SwiftUI
import Observation

/// A contact's own solbuild profile picture (owner, 2026-12-14: "make it so i can see the other guys and ANYONE who
/// uploads a profile picture on solbuild and has their number attached"): a Paragon contact whose number is on a solbuild
/// login with a picture (or who is linked to one) wears that picture instead of the brand mark, on the inbox row and
/// the conversation header, as on the desktop. One small list for the app (paragon_team_faces), asked again every
/// 15 minutes.
@Observable
@MainActor
final class TeamFaces {
    static let shared = TeamFaces()
    private(set) var byPerson: [String: Row] = [:]
    @ObservationIgnored private var loadedAt: Date = .distantPast
    @ObservationIgnored private var loading = false

    struct Row: Decodable, Hashable { let personId: String; let userId: String?; let photoUrl: String }

    func photo(for personId: String?) -> String? {
        load()
        guard let personId else { return nil }
        return byPerson[personId]?.photoUrl
    }

    func load(force: Bool = false) {
        guard !Demo.on, !loading, force || Date().timeIntervalSince(loadedAt) > 15 * 60 else { return }
        loading = true
        Task {
            defer { loading = false; loadedAt = Date() }
            guard let rows = try? await API.rpc("paragon_team_faces", as: [Row].self) else { return }
            byPerson = Dictionary(rows.map { ($0.personId, $0) }, uniquingKeysWith: { a, _ in a })
        }
    }
}

/// Their own picture when they have one, else the brand mark.
struct PersonMark: View {
    let personId: String?
    let name: String
    let brand: String?
    var size: CGFloat = 34
    var n: Int? = nil

    var body: some View {
        if let url = TeamFaces.shared.photo(for: personId) {
            Face(name: name, url: url, size: size)
        } else {
            BranchMark(brand: brand, size: size, n: n)
        }
    }
}
