import Foundation
import Observation
import AVFoundation
import CallKit
import PushKit
import TwilioVoice

/// Calls on the iPhone: the phone rings like a phone.
///
/// - **Ringing.** paragon-voice rings a member as `<Client><Identity>member
///   id</Identity>`, the same identity the desktop registers. This phone
///   registers that identity with Twilio against its PushKit (VoIP) token,
///   so Twilio's push wakes the app, even locked or closed, and CallKit shows
///   the system's incoming-call screen. Desktop and iPhone ring together;
///   whichever answers takes it. The VoIP token only reaches Twilio when the
///   server has the iPhone Push Credential (README, "Calls").
/// - **Placing.** `place(thread:)` starts a CallKit call and connects with
///   `thread_id`, exactly what the desktop sends; paragon-voice's `outbound`
///   picks the line.
/// - **Sounds** (founder, 2026-11-09). An incoming call rings "Low Classic"
///   (`Sounds/ringtone-low-classic.caf`, CallKit's `ringtoneSound`, which the
///   system loops until it is answered, declined or cancelled). An outgoing
///   call plays "Pulse" (`Sounds/ringback-pulse.caf`, looped by an
///   AVAudioPlayer) from `callDidStartRinging` until it connects or ends.
///   Nothing of ours plays once a call connects (the person who answered
///   could hear it). Levels (same day: rings were much louder than voices):
///   Pulse plays at `pulseVolume`, and Low Classic is mastered 6 dB quieter
///   (CallKit's ring follows the ringer volume, so the file is the lever).
///   The call's own voice is the system's: Twilio's DefaultAudioDevice puts
///   the session in playAndRecord / `.voiceChat`, and the volume buttons set it.
/// - **After a call** that connected, `ended` asks for a follow-up (the
///   founder's "Add promise" / "Follow up later"); the next call clears it.
///
/// Every CallKit/PushKit/Twilio callback arrives on the main queue (each is
/// set up that way below), so the nonisolated delegate methods step onto
/// the main actor with `MainActor.assumeIsolated`.
@Observable
@MainActor
final class CallManager: NSObject {
    static let shared = CallManager()

    enum Direction { case incoming, outgoing }
    enum Phase { case ringing, connecting, connected, reconnecting }

    struct Active: Equatable {
        let uuid: UUID
        let direction: Direction
        var name: String
        var brand: String?
        var thread: String
        var phase: Phase
        var connectedAt: Date?
        var muted = false
        var speaker = false
        /// The parent call's sid (the server's name for this call): the
        /// customer's leg on a call in, ours on a call out.
        var parent: String = ""
        /// The line on the call (the one the customer dialed on a call in).
        var line: String?
        /// Sitting in on a teammate's call (owner, 2026-12-08): listen only.
        /// `name` is the teammate, `parent` their call, `thread` its
        /// conversation, `listenWith` the person they are talking to.
        var listening = false
        var listenWith: String?
    }

    /// The branch's abbreviation first (founder, 2026-11-10: "WE MUST SHOW THE
    /// BRANCH ABBREVIATION SO WE KNOW HOW TO ANSWER"): "SH · Sonya Russell".
    static func callerName(_ name: String, brand: String?) -> String {
        // A branch member never sees a brand or line (founder, 2026-11-16).
        guard let brand, !BranchMember.on else { return name }
        return "\(Branch.of(brand).code) · \(name)"
    }

    /// Everyone added to the call (a conference), read every few seconds
    /// while connected so a teammate who was added sees the same list.
    private(set) var people: [CallPerson] = []
    private(set) var conference = false
    @ObservationIgnored private var peopleTask: Task<Void, Never>?

    private func watchPeople() {
        peopleTask?.cancel()
        peopleTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, let a = self.active, a.phase == .connected, !a.parent.isEmpty else { break }
                if let r = try? await API.callPeople(parent: a.parent) {
                    self.people = r.people ?? []
                    self.conference = r.conference ?? false
                }
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }

    /// Add a teammate or a number. Shows as "Joining…" at once.
    func add(member: String? = nil, number: String? = nil, name: String) {
        guard let a = active, !a.parent.isEmpty else { Toast.shared.show("The call is not connected yet", error: true); return }
        let tmp = CallPerson(key: "tmp-\(UUID().uuidString.prefix(6))", kind: member != nil ? "member" : "number", id: member ?? number ?? "", name: name, status: "joining", by: nil)
        people.append(tmp)
        conference = true
        Task {
            do {
                let r = try await API.callAdd(parent: a.parent, member: member, number: number)
                people = r.people ?? []
                conference = r.conference ?? true
            } catch {
                people.removeAll { $0.key == tmp.key }
                Toast.shared.show("Could not add \(name): \(error.localizedDescription)", error: true)
            }
        }
    }

    func remove(_ p: CallPerson) {
        guard let a = active, !p.key.hasPrefix("tmp-") else { return }
        Task {
            do { people = (try await API.callRemove(parent: a.parent, key: p.key)).people ?? people }
            catch { Toast.shared.show("Could not take them off: \(error.localizedDescription)", error: true) }
        }
    }

    /// Hand a call that came in to a teammate; our leg ends.
    func transfer(to t: CallTarget) {
        guard let a = active, a.direction == .incoming, !a.parent.isEmpty else { return }
        Task {
            do { try await API.voiceTransfer(parent: a.parent, to: t.id); Toast.shared.show("Handed to \(t.name.split(separator: " ").first.map(String.init) ?? t.name)") }
            catch { Toast.shared.show("Could not hand it over: \(error.localizedDescription)", error: true) }
        }
    }

    private(set) var active: Active?
    /// A connected call that just ended, for the follow-up banner.
    struct Ended: Equatable { let thread: String; let name: String; let at: Date }
    private(set) var ended: Ended?
    func clearEnded() { ended = nil }
    /// How long the after-call bar stays (founder, 2026-11-11: half of 30 s).
    static let endedSeconds: Double = 15
    /// Pulse's player volume (about -9 dB).
    static let pulseVolume: Float = 0.35
    var showScreen = false
    private(set) var ringReady = false
    private(set) var ringStatus = "Checking…"
    private(set) var micGranted = AVAudioApplication.shared.recordPermission == .granted

    @ObservationIgnored private var provider: CXProvider?
    private let controller = CXCallController()
    @ObservationIgnored private var registry: PKPushRegistry?
    @ObservationIgnored private var voipToken: Data?
    @ObservationIgnored private var invites: [UUID: CallInvite] = [:]
    @ObservationIgnored private var calls: [UUID: Call] = [:]
    @ObservationIgnored private var outgoingThread: [UUID: String] = [:]
    /// A sit-in leg being placed: its uuid → the teammate's call (paragon-voice's `listen`).
    @ObservationIgnored private var outgoingListen: [UUID: String] = [:]
    @ObservationIgnored private var endedByUs: Set<UUID> = []
    /// Our own calls out that we hung up (owner, 2026-12-17, the desktop's `hungByMe`), uuid → the conversation.
    /// Kept after the call is cleaned up, for ten minutes, so a call that still connects later is caught.
    @ObservationIgnored private var hungUpByMe: [UUID: String] = [:]
    @ObservationIgnored private var pushDone: (() -> Void)?
    @ObservationIgnored private var ringback: AVAudioPlayer?
    @ObservationIgnored private var endedClear: Task<Void, Never>?
    private let audioDevice = DefaultAudioDevice()

    // MARK: Start-up

    /// The account's ringtone changed (here or on the desktop): CallKit rings it from the next call.
    func applyRingtone() {
        guard let p = provider else { return }
        let c = p.configuration
        c.ringtoneSound = Ringtones.file
        p.configuration = c
    }

    /// From application(_:didFinishLaunchingWithOptions:). PushKit must be
    /// listening before launch ends, or a call that woke the app is lost.
    func start() {
        guard provider == nil else { return }
        TwilioVoiceSDK.audioDevice = audioDevice
        // The microphone chosen in Settings → Microphone & speaker, on every call.
        audioDevice.block = { DefaultAudioDevice.DefaultAVAudioSessionConfigurationBlock(); AudioPrefs.applyInput() }

        let config = CXProviderConfiguration()
        config.supportsVideo = false
        config.maximumCallGroups = 1
        config.maximumCallsPerCallGroup = 1
        config.supportedHandleTypes = [.generic, .phoneNumber]
        // Ring through CallKit, but stay out of the iPhone's Recents
        // (founder, 2026-11-11: "We want them to pop up but not show in our
        // iPhone call history"). Paragon keeps its own call history.
        config.includesCallsInRecents = false
        config.ringtoneSound = Ringtones.file
        let p = CXProvider(configuration: config)
        p.setDelegate(self, queue: nil)
        provider = p
        Task { @MainActor in await Ringtones.sync(); await Hangups.sync() }

        let r = PKPushRegistry(queue: .main)
        r.delegate = self
        r.desiredPushTypes = [.voIP]
        registry = r
    }

    /// Signed in (or the token changed): register this phone to ring.
    func signedIn() {
        micGranted = AVAudioApplication.shared.recordPermission == .granted
        Task { await registerForCalls() }
    }

    func askMic() {
        AVAudioApplication.requestRecordPermission { granted in
            Task { @MainActor in CallManager.shared.micGranted = granted }
        }
    }

    private func registerForCalls() async {
        guard let device = voipToken else {
            ringStatus = "Waiting for iOS to give this phone a calling token…"
            return
        }
        do {
            let t = try await API.voiceToken()
            guard t.pushReady != false else {
                ringReady = false
                ringStatus = "Not set up yet. A founder saves the iPhone push credential (see the README)."
                return
            }
            let ok: Bool = await withCheckedContinuation { cont in
                TwilioVoiceSDK.register(accessToken: t.token, deviceToken: device) { error in
                    if let error { NSLog("Paragon: Twilio register failed: \(error.localizedDescription)") }
                    cont.resume(returning: error == nil)
                }
            }
            ringReady = ok
            ringStatus = ok ? "Your calls ring here and on the desktop." : "Twilio didn't accept this phone. Tap to try again."
            try? await API.registerDevice(token: device.hex, kind: "voip")
        } catch {
            ringReady = false
            ringStatus = error.localizedDescription
        }
    }

    /// Signing out: this phone stops ringing for that person.
    func unregister() async {
        guard let device = voipToken else { return }
        if let t = try? await API.voiceToken() {
            await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                TwilioVoiceSDK.unregister(accessToken: t.token, deviceToken: device) { _ in cont.resume() }
            }
        }
        try? await API.unregisterDevice(token: device.hex)
        ringReady = false
        ringStatus = "Signed out."
    }

    // MARK: What the screens call

    /// A call to a person walled off for me, waiting for Call anyway / Never ask again (owner, 2026-11-23).
    struct WallAsk: Identifiable, Equatable {
        let thread: String, name: String, brand: String?, person: String, spokeFor: [String]
        var id: String { thread }
    }
    var wallAsk: WallAsk?

    /// The wall is asked on screen before anything dials: the voice menu's keypad never reached the server.
    /// An older server without the check falls through to that menu as before.
    func place(thread: String, name: String, brand: String?) {
        guard active == nil else { return }
        Task { @MainActor in
            if let w = try? await API.callWalled(thread), w.walled, let person = w.personId {
                wallAsk = WallAsk(thread: thread, name: name, brand: w.brand ?? brand, person: person, spokeFor: w.spokeFor ?? [])
                return
            }
            dial(thread: thread, name: name, brand: brand)
        }
    }

    func answerWall(forever: Bool?) {
        guard let ask = wallAsk else { return }
        wallAsk = nil
        guard let forever else { return }
        Task { @MainActor in
            do { try await API.wallOverride(person: ask.person, forever: forever) }
            catch { Toast.shared.show("Could not lift the wall: \(error.localizedDescription)", error: true); return }
            dial(thread: ask.thread, name: ask.name, brand: ask.brand)
        }
    }

    private func dial(thread: String, name: String, brand: String?) {
        guard active == nil else { return }
        ended = nil
        if AVAudioApplication.shared.recordPermission == .undetermined { askMic() }
        let uuid = UUID()
        outgoingThread[uuid] = thread
        active = Active(uuid: uuid, direction: .outgoing, name: name, brand: brand, thread: thread, phase: .connecting)
        showScreen = true
        // Who's on the phone (Build 25): the team re-reads once the server has this call.
        TeamStore.shared.refreshSoon(after: 2500)
        let action = CXStartCallAction(call: uuid, handle: CXHandle(type: .generic, value: name))
        controller.request(CXTransaction(action: action)) { error in
            Task { @MainActor in
                let me = CallManager.shared
                if let error {
                    NSLog("Paragon: start call refused: \(error.localizedDescription)")
                    me.cleanup(uuid)
                    return
                }
                let update = CXCallUpdate()
                update.remoteHandle = CXHandle(type: .generic, value: name)
                update.localizedCallerName = CallManager.callerName(name, brand: brand)
                update.hasVideo = false
                update.supportsDTMF = true
                update.supportsHolding = false
                update.supportsGrouping = false
                update.supportsUngrouping = false
                me.provider?.reportCall(with: uuid, updated: update)
            }
        }
    }

    /// Sit in on a teammate's call (owner, 2026-12-08: "we cant listen in on calls on mobile.. fix
    /// that"; the desktop's since 2026-11-11). Founders and managers only (the server says so too).
    /// paragon-voice `control` `listen` moves their call into its conference without a sound and
    /// answers with the call's sid; this phone then joins it with `listen`, muted, and the server's
    /// TwiML joins it muted as well, so nothing said here can reach the call. Nobody on the call is
    /// told, and the listener is never in its people. Through CallKit like any call (the audio
    /// session, the lock screen, the earpiece), but no ring, no Recents, no keypad, hold or
    /// transfer, and CallKit's unmute is refused. Stop listening (`end()`) ends this leg alone;
    /// their call ending ends it too.
    func listen(member: String, name: String) {
        let first = name.split(separator: " ").first.map(String.init) ?? name
        guard active == nil else { Toast.shared.show("You are already on a call", error: true); return }
        ended = nil
        if AVAudioApplication.shared.recordPermission == .undetermined { askMic() }
        let uuid = UUID()
        var a = Active(uuid: uuid, direction: .outgoing, name: name, brand: nil, thread: "", phase: .connecting)
        a.listening = true
        a.muted = true
        active = a
        showScreen = true
        Task { @MainActor in
            do {
                let r = try await API.callListen(member: member)
                // Stopped before the server answered.
                guard self.active?.uuid == uuid else { return }
                self.set(uuid) { x in
                    x.parent = r.parent
                    x.thread = r.threadId ?? ""
                    if let t = r.teammate, !t.isEmpty { x.name = t }
                }
                self.outgoingListen[uuid] = r.parent
                let shown = "Sitting in · \(self.active?.name ?? name)"
                let action = CXStartCallAction(call: uuid, handle: CXHandle(type: .generic, value: shown))
                self.controller.request(CXTransaction(action: action)) { error in
                    Task { @MainActor in
                        let me = CallManager.shared
                        if let error {
                            NSLog("Paragon: sit in refused: \(error.localizedDescription)")
                            Toast.shared.show("Could not sit in on \(first)'s call", error: true)
                            me.cleanup(uuid)
                            return
                        }
                        let update = CXCallUpdate()
                        update.remoteHandle = CXHandle(type: .generic, value: shown)
                        update.localizedCallerName = shown
                        update.hasVideo = false
                        update.supportsDTMF = false
                        update.supportsHolding = false
                        update.supportsGrouping = false
                        update.supportsUngrouping = false
                        me.provider?.reportCall(with: uuid, updated: update)
                    }
                }
                // Who they are talking to, for the screen.
                if let t = r.threadId, let card = try? await API.callCard(t, parent: r.parent) {
                    self.set(uuid) { $0.listenWith = card.name; $0.brand = card.brand }
                }
            } catch {
                if self.active?.uuid == uuid { self.cleanup(uuid) }
                Toast.shared.show("Could not sit in on \(first)'s call: \(error.localizedDescription)", error: true)
            }
        }
    }

    /// Answer from inside the app (the system screen answers on its own).
    func answer() {
        guard let a = active, a.direction == .incoming else { return }
        controller.request(CXTransaction(action: CXAnswerCallAction(call: a.uuid))) { _ in }
    }

    func end() {
        guard let a = active else { return }
        endedByUs.insert(a.uuid)
        controller.request(CXTransaction(action: CXEndCallAction(call: a.uuid))) { error in
            if error != nil { Task { @MainActor in CallManager.shared.forceEnd(a.uuid) } }
        }
    }

    func toggleMute() {
        guard let a = active, !a.listening else { return }
        controller.request(CXTransaction(action: CXSetMutedCallAction(call: a.uuid, muted: !a.muted))) { _ in }
    }

    func toggleSpeaker() {
        guard var a = active else { return }
        a.speaker.toggle()
        let on = a.speaker
        audioDevice.block = {
            DefaultAudioDevice.DefaultAVAudioSessionConfigurationBlock()
            AudioPrefs.applyInput()
            try? AVAudioSession.sharedInstance().overrideOutputAudioPort(on ? .speaker : .none)
        }
        audioDevice.block()
        active = a
    }

    func digits(_ d: String) {
        guard let a = active, !a.listening else { return }
        controller.request(CXTransaction(action: CXPlayDTMFCallAction(call: a.uuid, digits: d, type: .singleTone))) { _ in }
    }

    /// Ringing: let Atlas take it (the desktop's "Send to Atlas").
    func sendToAtlas() {
        guard let a = active, a.direction == .incoming, let invite = invites[a.uuid],
              let parent = invite.customParameters?["parent"] else { return }
        Task {
            try? await API.voiceControl(action: "to_atlas", parent: parent)
            end()
        }
    }

    // MARK: Bookkeeping

    /// Pulse, while our call rings the other end. Plays in the call's audio
    /// session (CallKit activates it), so it follows speaker and route.
    private func startRingback() {
        if ringback == nil, let url = Bundle.main.url(forResource: "ringback-pulse", withExtension: "caf") {
            ringback = try? AVAudioPlayer(contentsOf: url)
            ringback?.numberOfLoops = -1
            ringback?.volume = Self.pulseVolume
            ringback?.prepareToPlay()
        }
        // A late 'ringing' after the answer must never start it.
        guard active?.phase != .connected, active?.connectedAt == nil else { return }
        guard let p = ringback, !p.isPlaying else { return }
        p.currentTime = 0
        p.play()
    }

    private func stopRingback() {
        ringback?.stop()
        ringback?.currentTime = 0
    }

    private func cleanup(_ uuid: UUID) {
        // The hang-up sound (owner, 2026-12-11): once, when a call that was up (or our call out while it rang) ends.
        let wasUp = active.map { $0.uuid == uuid && !$0.listening && ($0.connectedAt != nil || outgoingThread[uuid] != nil) } ?? false
        if active?.uuid == uuid { stopRingback() }
        if let a = active, a.uuid == uuid, a.connectedAt != nil, !a.thread.isEmpty, !a.listening {
            let e = Ended(thread: a.thread, name: a.name, at: Date())
            ended = e
            endedClear?.cancel()
            endedClear = Task { [weak self] in
                try? await Task.sleep(for: .seconds(CallManager.endedSeconds))
                guard !Task.isCancelled else { return }
                if self?.ended == e { self?.ended = nil }
            }
        }
        invites[uuid] = nil
        calls[uuid] = nil
        outgoingThread[uuid] = nil
        outgoingListen[uuid] = nil
        endedByUs.remove(uuid)
        if active?.uuid == uuid {
            active = nil
            showScreen = false
            // Off the phone: the team (and every "on the phone" mark) re-reads.
            TeamStore.shared.refreshSoon()
            peopleTask?.cancel()
            people = []
            conference = false
        }
        if calls.isEmpty {
            audioDevice.block = { DefaultAudioDevice.DefaultAVAudioSessionConfigurationBlock(); AudioPrefs.applyInput() }
        }
        if wasUp && calls.isEmpty {
            // A moment after CallKit lets go of the audio.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                if self?.calls.isEmpty ?? true { Hangups.play() }
            }
        }
    }

    /// Hanging up ends the call at Twilio too (owner, 2026-12-17: Taylor hung up on Timothy Linskey before he
    /// answered, he answered anyway and she heard him). The Voice SDK's own hang-up can be lost, above all while
    /// the call is still being set up, so for my own calls out (never a call in, never a sit-in) the app also asks
    /// `paragon-call-hangup` to end it at Twilio: by the call's sid, else my newest call out on the conversation.
    /// Remembered, so a call I hung up that is answered later is dropped at once (`callDidConnect`).
    private func hangUpAtTwilio(_ uuid: UUID) {
        guard hungUpByMe[uuid] == nil, outgoingListen[uuid] == nil else { return }
        let a = active?.uuid == uuid ? active : nil
        if let a, a.direction != .outgoing || a.listening { return }
        guard let thread = outgoingThread[uuid] ?? a?.thread else { return }
        hungUpByMe[uuid] = thread
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(600))
            self?.hungUpByMe[uuid] = nil
        }
        // Nothing reached Twilio yet (the token was still loading): nothing to end there, and it never dials.
        guard let call = calls[uuid] else { return }
        let sid = call.sid
        var parent: String? = sid.isEmpty ? nil : sid
        if parent == nil, let p = a?.parent, !p.isEmpty { parent = p }
        Task { try? await API.callHangup(parent: parent, thread: thread) }
    }

    private func forceEnd(_ uuid: UUID) {
        hangUpAtTwilio(uuid)
        if let invite = invites[uuid] { invite.reject() }
        calls[uuid]?.disconnect()
        provider?.reportCall(with: uuid, endedAt: Date(), reason: .remoteEnded)
        cleanup(uuid)
    }

    private func set(_ uuid: UUID?, _ change: (inout Active) -> Void) {
        guard let uuid, var a = active, a.uuid == uuid else { return }
        change(&a)
        active = a
    }

    /// Put the person's name on the incoming-call screen once the card is in.
    private func nameIncoming(_ uuid: UUID, thread: String) async {
        let parent = active?.uuid == uuid ? active?.parent : nil
        guard !thread.isEmpty, let card = try? await API.callCard(thread, parent: parent) else { return }
        let update = CXCallUpdate()
        update.localizedCallerName = Self.callerName(card.name, brand: card.brand)
        provider?.reportCall(with: uuid, updated: update)
        set(uuid) { $0.name = card.name; $0.brand = card.brand; $0.line = card.line }
    }

    fileprivate func pushHandled() {
        pushDone?()
        pushDone = nil
    }
}

// MARK: - PushKit

extension CallManager: PKPushRegistryDelegate {
    nonisolated func pushRegistry(_ registry: PKPushRegistry, didUpdate credentials: PKPushCredentials, for type: PKPushType) {
        let token = credentials.token
        MainActor.assumeIsolated {
            self.voipToken = token
            Task { if (try? await Supa.client.auth.session) != nil { await self.registerForCalls() } }
        }
    }

    nonisolated func pushRegistry(_ registry: PKPushRegistry, didInvalidatePushTokenFor type: PKPushType) {
        MainActor.assumeIsolated {
            self.voipToken = nil
            self.ringReady = false
        }
    }

    nonisolated func pushRegistry(_ registry: PKPushRegistry, didReceiveIncomingPushWith payload: PKPushPayload, for type: PKPushType, completion: @escaping () -> Void) {
        let dict = payload.dictionaryPayload
        MainActor.assumeIsolated {
            self.pushDone = completion
            if !TwilioVoiceSDK.handleNotification(dict, delegate: self, delegateQueue: nil) {
                // iOS ends an app that takes a VoIP push without reporting a
                // call, so a push that isn't a call is reported and ended.
                let uuid = UUID()
                let update = CXCallUpdate()
                update.remoteHandle = CXHandle(type: .generic, value: "Paragon")
                self.provider?.reportNewIncomingCall(with: uuid, update: update) { _ in
                    Task { @MainActor in
                        CallManager.shared.provider?.reportCall(with: uuid, endedAt: Date(), reason: .failed)
                        CallManager.shared.pushHandled()
                    }
                }
            }
        }
    }
}

// MARK: - Twilio: invites

extension CallManager: NotificationDelegate {
    nonisolated func callInviteReceived(callInvite: CallInvite) {
        MainActor.assumeIsolated {
            let uuid = callInvite.uuid
            let thread = callInvite.customParameters?["thread_id"] ?? ""
            self.invites[uuid] = callInvite
            let from = callInvite.from?.replacingOccurrences(of: "client:", with: "") ?? "Paragon"
            let update = CXCallUpdate()
            update.remoteHandle = CXHandle(type: from.hasPrefix("+") ? .phoneNumber : .generic, value: from)
            update.localizedCallerName = from.hasPrefix("+") ? from : "Incoming call"
            update.hasVideo = false
            update.supportsDTMF = true
            update.supportsHolding = false
            update.supportsGrouping = false
            update.supportsUngrouping = false
            if self.active == nil {
                self.ended = nil
                var a = Active(uuid: uuid, direction: .incoming, name: from, brand: nil, thread: thread, phase: .ringing)
                a.parent = callInvite.customParameters?["parent"] ?? ""
                self.active = a
            }
            self.provider?.reportNewIncomingCall(with: uuid, update: update) { error in
                Task { @MainActor in
                    let me = CallManager.shared
                    if let error {
                        // Focus / Do Not Disturb, or iOS already busy: step aside, never decline. A decline
                        // on one device stops the ring on every device of this person (founder,
                        // 2026-11-16: a call passed to Ryan rang once on his desktop).
                        NSLog("Paragon: incoming call refused by iOS: \(error.localizedDescription)")
                        me.cleanup(uuid)
                    } else {
                        await me.nameIncoming(uuid, thread: thread)
                    }
                    me.pushHandled()
                }
            }
        }
    }

    nonisolated func cancelledCallInviteReceived(cancelledCallInvite: CancelledCallInvite, error: Error) {
        let sid = cancelledCallInvite.callSid
        MainActor.assumeIsolated {
            // Answered on the desktop, or the caller hung up.
            guard let uuid = self.invites.first(where: { $0.value.callSid == sid })?.key else { return }
            self.provider?.reportCall(with: uuid, endedAt: Date(), reason: .answeredElsewhere)
            self.cleanup(uuid)
        }
    }
}

// MARK: - Twilio: a call in progress

extension CallManager: CallDelegate {
    nonisolated func callDidStartRinging(call: Call) {
        let uuid = call.uuid
        MainActor.assumeIsolated {
            if let uuid, self.hungUpByMe[uuid] != nil { return }
            self.set(uuid) { $0.phase = .ringing }
            if let uuid, self.active?.uuid == uuid, self.active?.direction == .outgoing, self.active?.listening != true { self.startRingback() }
        }
    }

    nonisolated func callDidConnect(call: Call) {
        let uuid = call.uuid
        let sid = call.sid
        MainActor.assumeIsolated {
            self.stopRingback()
            // A call I already hung up was answered anyway (owner, 2026-12-17): end it here and at Twilio
            // again, and never show it.
            if let uuid, let thread = self.hungUpByMe[uuid] {
                call.disconnect()
                Task { try? await API.callHangup(parent: sid.isEmpty ? nil : sid, thread: thread) }
                if self.active?.uuid == uuid {
                    self.provider?.reportCall(with: uuid, endedAt: Date(), reason: .remoteEnded)
                    self.cleanup(uuid)
                }
                return
            }
            if let uuid, self.active?.direction == .outgoing { self.provider?.reportOutgoingCall(with: uuid, connectedAt: Date()) }
            self.set(uuid) { a in
                a.phase = .connected; a.connectedAt = Date()
                if a.direction == .outgoing, a.parent.isEmpty { a.parent = sid }
            }
            // Sitting in: muted here (the server's conference has us muted too), and the system's
            // call screen shows it muted. Not on the call's people, so nothing to read.
            if let uuid, let a = self.active, a.uuid == uuid, a.listening {
                self.calls[uuid]?.isMuted = true
                self.controller.request(CXTransaction(action: CXSetMutedCallAction(call: uuid, muted: true))) { _ in }
                return
            }
            self.watchPeople()
            TeamStore.shared.refreshSoon()
        }
    }

    nonisolated func call(call: Call, isReconnectingWithError error: Error) {
        let uuid = call.uuid
        MainActor.assumeIsolated { self.set(uuid) { $0.phase = .reconnecting } }
    }

    nonisolated func callDidReconnect(call: Call) {
        let uuid = call.uuid
        MainActor.assumeIsolated { self.set(uuid) { $0.phase = .connected } }
    }

    /// An outgoing call that ends with Twilio's 31005 "General error" while it
    /// still rings, or within 10 s of the answer, is the far end hanging up
    /// (during the recording whisper, say): "Call ended", not a failure.
    /// No token, no mic, no network keep their own message.
    private func hungUpRightAway(_ uuid: UUID?, _ error: Error?) -> Bool {
        guard let error, let a = active, a.uuid == uuid, !a.listening else { return false }
        let code = (error as NSError).code
        guard code == 31005 || code == 31000 else { return false }
        if let at = a.connectedAt { return Date().timeIntervalSince(at) < 10 }
        return a.direction == .outgoing && a.phase == .ringing
    }

    nonisolated func callDidFailToConnect(call: Call, error: Error) {
        let uuid = call.uuid
        MainActor.assumeIsolated {
            NSLog("Paragon: call failed: \(error.localizedDescription)")
            self.stopRingback()
            guard let uuid else { return }
            // One I hung up: nothing to say, it is already over here.
            if self.hungUpByMe[uuid] != nil, self.active?.uuid != uuid { self.calls[uuid] = nil; return }
            let hungUp = self.hungUpRightAway(uuid, error)
            self.provider?.reportCall(with: uuid, endedAt: Date(), reason: hungUp ? .remoteEnded : .failed)
            if let a = self.active, a.uuid == uuid, a.listening {
                Toast.shared.show("Could not sit in: \(error.localizedDescription)", error: true)
            } else {
                Toast.shared.show(hungUp ? "Call ended · They hung up right away" : "Call problem: \(error.localizedDescription)", error: !hungUp)
            }
            self.cleanup(uuid)
        }
    }

    nonisolated func callDidDisconnect(call: Call, error: Error?) {
        let uuid = call.uuid
        MainActor.assumeIsolated {
            self.stopRingback()
            guard let uuid else { return }
            if self.hungUpByMe[uuid] != nil, self.active?.uuid != uuid { self.calls[uuid] = nil; return }
            let hungUp = self.hungUpRightAway(uuid, error)
            if !self.endedByUs.contains(uuid) {
                self.provider?.reportCall(with: uuid, endedAt: Date(), reason: error == nil || hungUp ? .remoteEnded : .failed)
            }
            if hungUp { Toast.shared.show("Call ended · They hung up right away") }
            // Their call ended (or moved on), so the sit-in ended with it.
            if let a = self.active, a.uuid == uuid, a.listening, !self.endedByUs.contains(uuid) {
                let first = a.name.split(separator: " ").first.map(String.init) ?? a.name
                Toast.shared.show("\(first)'s call ended")
            }
            self.cleanup(uuid)
        }
    }
}

// MARK: - CallKit

extension CallManager: CXProviderDelegate {
    nonisolated func providerDidReset(_ provider: CXProvider) {
        MainActor.assumeIsolated {
            self.stopRingback()
            self.audioDevice.isEnabled = false
            for (_, c) in self.calls { c.disconnect() }
            for (_, i) in self.invites { i.reject() }
            for u in Array(self.calls.keys) + Array(self.invites.keys) { self.cleanup(u) }
        }
    }

    nonisolated func provider(_ provider: CXProvider, perform action: CXStartCallAction) {
        let uuid = action.callUUID
        MainActor.assumeIsolated {
            provider.reportOutgoingCall(with: uuid, startedConnectingAt: Date())
            let listen = self.outgoingListen[uuid]
            let thread = self.outgoingThread[uuid]
            guard listen != nil || thread != nil else { action.fail(); self.cleanup(uuid); return }
            // A sit-in sends `listen` (the teammate's call) and nothing else, as the desktop does.
            let params: [String: String] = listen.map { ["listen": $0] } ?? ["thread_id": thread ?? ""]
            Task {
                do {
                    let t = try await API.voiceToken()
                    // Hung up while the token loaded: never dial it (it would ring them with nobody here).
                    if self.hungUpByMe[uuid] != nil || (self.outgoingThread[uuid] == nil && self.outgoingListen[uuid] == nil) {
                        action.fail()
                        return
                    }
                    let options = ConnectOptions(accessToken: t.token) { b in
                        b.params = params
                        b.uuid = uuid
                    }
                    let call = TwilioVoiceSDK.connect(options: options, delegate: self)
                    if listen != nil { call.isMuted = true }
                    self.calls[uuid] = call
                    action.fulfill()
                } catch {
                    NSLog("Paragon: no voice token: \(error.localizedDescription)")
                    action.fail()
                    self.cleanup(uuid)
                }
            }
        }
    }

    nonisolated func provider(_ provider: CXProvider, perform action: CXAnswerCallAction) {
        let uuid = action.callUUID
        MainActor.assumeIsolated {
            guard let invite = self.invites[uuid] else { action.fail(); return }
            let options = AcceptOptions(callInvite: invite) { b in b.uuid = invite.uuid }
            self.calls[uuid] = invite.accept(options: options, delegate: self)
            self.invites[uuid] = nil
            self.set(uuid) { $0.phase = .connecting }
            self.showScreen = true
            action.fulfill()
        }
    }

    nonisolated func provider(_ provider: CXProvider, perform action: CXEndCallAction) {
        let uuid = action.callUUID
        MainActor.assumeIsolated {
            self.endedByUs.insert(uuid)
            self.hangUpAtTwilio(uuid)
            if let invite = self.invites[uuid] { invite.reject(); self.cleanup(uuid) }
            else if let call = self.calls[uuid] { call.disconnect() }
            else { self.cleanup(uuid) }
            action.fulfill()
        }
    }

    nonisolated func provider(_ provider: CXProvider, perform action: CXSetMutedCallAction) {
        let uuid = action.callUUID, muted = action.isMuted
        MainActor.assumeIsolated {
            guard let call = self.calls[uuid] else { action.fail(); return }
            // Sitting in stays muted: CallKit's own Mute button cannot open the microphone.
            if !muted, let a = self.active, a.uuid == uuid, a.listening { action.fail(); return }
            call.isMuted = muted
            self.set(uuid) { $0.muted = muted }
            action.fulfill()
        }
    }

    nonisolated func provider(_ provider: CXProvider, perform action: CXPlayDTMFCallAction) {
        let uuid = action.callUUID, digits = action.digits
        MainActor.assumeIsolated {
            guard let call = self.calls[uuid], self.active?.listening != true else { action.fail(); return }
            call.sendDigits(digits)
            action.fulfill()
        }
    }

    nonisolated func provider(_ provider: CXProvider, timedOutPerforming action: CXAction) {
        action.fulfill()
    }

    nonisolated func provider(_ provider: CXProvider, didActivate audioSession: AVAudioSession) {
        MainActor.assumeIsolated { self.audioDevice.isEnabled = true }
    }

    nonisolated func provider(_ provider: CXProvider, didDeactivate audioSession: AVAudioSession) {
        MainActor.assumeIsolated { self.audioDevice.isEnabled = false }
    }
}

extension Data {
    /// An APNs / PushKit token as the hex string servers expect.
    var hex: String { map { String(format: "%02x", $0) }.joined() }
}
