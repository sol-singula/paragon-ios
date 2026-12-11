import AVFoundation
import Foundation
import Supabase

/// The hang-up sound (owner, 2026-12-11: "add the option in the change ringtone area to choose any of these ... then
/// set warm fade to default. make it so they can also upload a maximum 5 second audio clip as their hang up noise").
/// The account's, like the ringtone: `ui_prefs.hangup`, a built-in id (bundled `Sounds/hangup-<id>.caf`, made by the
/// paragon repo's web/scripts/hangups.py) or "mine:<path>", a clip of up to 5 s uploaded on the desktop, downloaded
/// once from the paragon-ringtones bucket and kept in Caches. Plays once when a call that was up ends.
enum Hangups {
    struct Sound: Identifiable, Hashable { let id: String; let name: String; let feel: String }
    static let fallback = "warm-fade"
    static let maxSeconds: TimeInterval = 5
    static let all: [Sound] = [
        .init(id: "warm-fade", name: "Warm fade", feel: "A soft chord that fades out"),
        .init(id: "warm-fade-short", name: "Warm fade, short", feel: "The same chord, half as long"),
        .init(id: "low-warm-fade", name: "Low warm fade", feel: "An octave lower, calmer"),
        .init(id: "warm-step-down", name: "Warm step down", feel: "The chord, then a lower one"),
        .init(id: "rolled-fade", name: "Rolled fade", feel: "The notes rolled, then fading"),
        .init(id: "soft-seventh", name: "Soft seventh", feel: "A gentle, dreamier chord"),
        .init(id: "open-fifth", name: "Open fifth", feel: "Two warm notes"),
        .init(id: "sinking-fade", name: "Sinking fade", feel: "Drifts down as it fades"),
        .init(id: "felt-keys", name: "Felt keys", feel: "A soft, piano-like chord"),
        .init(id: "warm-hum", name: "Warm hum", feel: "A low hum, the most subtle"),
    ]
    private static let key = "paragon.hangup"
    private static let nameKey = "paragon.hangup.name"

    static var chosen: String {
        get { UserDefaults.standard.string(forKey: key) ?? fallback }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }
    static var mineName: String? {
        get { UserDefaults.standard.string(forKey: nameKey) }
        set { UserDefaults.standard.set(newValue, forKey: nameKey) }
    }
    static var isMine: Bool { chosen.hasPrefix("mine:") }

    @MainActor static func sync() async {
        guard let p = try? await API.uiPrefs(), let h = p.hangup, !h.isEmpty else { return }
        chosen = h
        if let n = p.hangupName { mineName = n }
        if isMine { _ = await localMine() }
    }

    @MainActor static func choose(_ id: String) async {
        chosen = id
        _ = try? await API.uiPrefsSet(["hangup": id])
    }

    /// The desktop upload, downloaded once into Caches (named by its path, so a new upload is a new file).
    static func localMine() async -> URL? {
        guard isMine else { return nil }
        let path = String(chosen.dropFirst(5))
        let name = path.replacingOccurrences(of: "/", with: "_")
        guard let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else { return nil }
        let file = dir.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: file.path) { return file }
        guard let data = try? await Supa.client.storage.from("paragon-ringtones").download(path: path) else { return nil }
        try? data.write(to: file)
        return file
    }

    static func bundled(_ id: String) -> URL? {
        let known = all.contains(where: { $0.id == id }) ? id : fallback
        return Bundle.main.url(forResource: "hangup-\(known)", withExtension: "caf")
    }

    /// The sound to play for a choice now (a clip not downloaded yet plays Warm fade this once).
    static func url(_ id: String) -> URL? {
        if id.hasPrefix("mine:") {
            let path = String(id.dropFirst(5)).replacingOccurrences(of: "/", with: "_")
            if let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first {
                let f = dir.appendingPathComponent(path)
                if FileManager.default.fileExists(atPath: f.path) { return f }
            }
            Task { _ = await localMine() }
            return bundled(fallback)
        }
        return bundled(id)
    }

    private static var player: AVAudioPlayer?
    /// Once, at the end of a call. Never longer than 5 seconds.
    static func play(volume: Float = 0.4) {
        guard let u = url(chosen), let p = try? AVAudioPlayer(contentsOf: u) else { return }
        try? AVAudioSession.sharedInstance().setCategory(.playback, options: [.mixWithOthers])
        try? AVAudioSession.sharedInstance().setActive(true)
        p.volume = volume
        p.play()
        player = p
        DispatchQueue.main.asyncAfter(deadline: .now() + maxSeconds) { if player === p { p.stop(); player = nil } }
    }
}
