import AVFoundation
import SwiftUI

/// The ringtone is the account's (owner, 2026-12-03: "if we change the ringtone on desktop or vice versa, its account
/// wide so that way if it rings on mobile it is the correct ringtone"). One key, `ui_prefs.ringtone`, written by the
/// desktop's picker and this one; read at launch and whenever the app comes to the front, and kept in UserDefaults so
/// CallKit rings it even when a VoIP push wakes the app with no network yet. The 21 built-in tones are bundled
/// (`Sounds/ringtone-<id>.caf`, from the desktop's mp3s, 6 dB down like Low Classic). A desktop upload ("mine:…")
/// is not in the app bundle, which is all CallKit can ring, so the iPhone rings Low Classic for it and says so.
enum Ringtones {
    struct Tone: Identifiable, Hashable { let id: String; let name: String; let feel: String }
    static let fallback = "low-classic"
    static let all: [Tone] = [
        .init(id: "low-classic", name: "Low Classic", feel: "A classic bell, an octave low"),
        .init(id: "dewdrop", name: "Dewdrop", feel: "Marimba, three notes up"),
        .init(id: "driftwood", name: "Driftwood", feel: "Low marimba"),
        .init(id: "lantern", name: "Lantern", feel: "Two soft bells"),
        .init(id: "morning", name: "Morning", feel: "Kalimba, a little tune"),
        .init(id: "tide", name: "Tide", feel: "Glass, slow"),
        .init(id: "ember", name: "Ember", feel: "Bell, two and two"),
        .init(id: "meadow", name: "Meadow", feel: "Marimba, bright"),
        .init(id: "pebble", name: "Pebble", feel: "Plucked, short"),
        .init(id: "linen", name: "Linen", feel: "A warm chord"),
        .init(id: "harbor", name: "Harbor", feel: "Low bells"),
        .init(id: "willow", name: "Willow", feel: "Kalimba, falling"),
        .init(id: "halo", name: "Halo", feel: "High glass"),
        .init(id: "breeze", name: "Breeze", feel: "Marimba, two phrases"),
        .init(id: "copper", name: "Copper", feel: "Bells, three notes"),
        .init(id: "velvet", name: "Velvet", feel: "Two soft chords"),
        .init(id: "sparrow", name: "Sparrow", feel: "Plucked, high"),
        .init(id: "orbit", name: "Orbit", feel: "Marimba, a run up"),
        .init(id: "still-water", name: "Still Water", feel: "One chime, twice"),
        .init(id: "hearth", name: "Hearth", feel: "Low kalimba"),
        .init(id: "lumen", name: "Lumen", feel: "Chimes, a bright chord"),
    ]
    private static let key = "paragon.ringtone"

    /// The account's choice as last seen (may be a desktop upload, "mine:…").
    static var chosen: String {
        get { UserDefaults.standard.string(forKey: key) ?? fallback }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }
    static var isUpload: Bool { chosen.hasPrefix("mine:") }

    /// The bundled file CallKit rings for the choice.
    static var file: String {
        let id = all.contains(where: { $0.id == chosen }) ? chosen : fallback
        return "ringtone-\(id).caf"
    }

    /// The account's ringtone from the server (the desktop may have changed it).
    @MainActor static func sync() async {
        guard let p = try? await API.uiPrefs(), let r = p.ringtone, !r.isEmpty else { return }
        if r != chosen { chosen = r; CallManager.shared.applyRingtone() }
    }

    /// Chosen here: this iPhone at once, then the account (every computer).
    @MainActor static func choose(_ id: String) async {
        chosen = id
        CallManager.shared.applyRingtone()
        _ = try? await API.uiPrefsSet(["ringtone": id])
    }
}

struct RingtonesView: View {
    @State private var chosen = Ringtones.chosen
    @State private var player: AVAudioPlayer?
    @State private var playing: String?
    @State private var hangup = Hangups.chosen

    var body: some View {
        List {
            if Ringtones.isUpload && chosen == Ringtones.chosen {
                Section {
                    Text("Your ringtone is one you uploaded on the computer. The iPhone can only ring its built-in tones, so it rings Low Classic. Pick one here to ring the same everywhere.")
                        .font(.meta).foregroundStyle(Theme.amber)
                }
                .listRowBackground(Theme.card)
            }
            Section(label: "Ringtone") {
                ForEach(Ringtones.all) { t in
                    HStack(spacing: 12) {
                        Button { pick(t.id) } label: {
                            HStack(spacing: 12) {
                                Image(systemName: chosen == t.id ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(chosen == t.id ? Theme.teal : Theme.muted)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(t.name).font(.ui).foregroundStyle(Theme.text)
                                    Text(t.feel).font(.meta).foregroundStyle(Theme.muted)
                                }
                                Spacer()
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        Button { preview(t.id) } label: {
                            Image(systemName: playing == t.id ? "stop.circle" : "play.circle")
                                .font(.title3).foregroundStyle(Theme.cyan)
                        }
                        .buttonStyle(.plain)
                    }
                }
            } footer: {
                Text("The same ringtone on every computer and this iPhone. Change it here or on the desktop.")
                    .font(.meta).foregroundStyle(Theme.muted)
            }
            .listRowBackground(Theme.card)

            Section(label: "Hang-up sound") {
                if hangup.hasPrefix("mine:") {
                    hangupRow(id: hangup, name: Hangups.mineName ?? "Your clip", feel: "Your clip, uploaded on the computer")
                }
                ForEach(Hangups.all) { h in hangupRow(id: h.id, name: h.name, feel: h.feel) }
            } footer: {
                Text("Plays once when a call ends. To use your own clip (5 seconds at most), upload it in Paragon on the computer: Ringtone, Hang-up sound.")
                    .font(.meta).foregroundStyle(Theme.muted)
            }
            .listRowBackground(Theme.card)
        }
        .scrollContentBackground(.hidden)
        .background(Theme.bg)
        .navigationTitle("Ringtone")
        .task { await Ringtones.sync(); chosen = Ringtones.chosen; await Hangups.sync(); hangup = Hangups.chosen }
        .onDisappear { player?.stop() }
    }

    private func hangupRow(id: String, name: String, feel: String) -> some View {
        HStack(spacing: 12) {
            Button {
                hangup = id
                Task { await Hangups.choose(id) }
                previewHangup(id, force: true)
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: hangup == id ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(hangup == id ? Theme.teal : Theme.muted)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(name).font(.ui).foregroundStyle(Theme.text)
                        Text(feel).font(.meta).foregroundStyle(Theme.muted)
                    }
                    Spacer()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button { previewHangup(id) } label: {
                Image(systemName: playing == "h:" + id ? "stop.circle" : "play.circle")
                    .font(.title3).foregroundStyle(Theme.cyan)
            }
            .buttonStyle(.plain)
        }
    }

    private func previewHangup(_ id: String, force: Bool = false) {
        player?.stop()
        let key = "h:" + id
        if playing == key && !force { playing = nil; return }
        guard let url = Hangups.url(id) else { return }
        try? AVAudioSession.sharedInstance().setCategory(.playback)
        player = try? AVAudioPlayer(contentsOf: url)
        player?.play()
        playing = key
        let len = min(player?.duration ?? 2, Hangups.maxSeconds)
        DispatchQueue.main.asyncAfter(deadline: .now() + len) {
            if playing == key { playing = nil; player?.stop() }
        }
    }

    private func pick(_ id: String) {
        chosen = id
        Task { await Ringtones.choose(id) }
        preview(id, force: true)
    }

    private func preview(_ id: String, force: Bool = false) {
        player?.stop()
        if playing == id && !force { playing = nil; return }
        guard let url = Bundle.main.url(forResource: "ringtone-\(id)", withExtension: "caf") else { return }
        try? AVAudioSession.sharedInstance().setCategory(.playback)
        player = try? AVAudioPlayer(contentsOf: url)
        player?.play()
        playing = id
        let len = player?.duration ?? 3
        DispatchQueue.main.asyncAfter(deadline: .now() + len) { if playing == id { playing = nil } }
    }
}
