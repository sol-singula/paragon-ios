import AVFoundation
import Foundation

/// Voice to text in the message box (owner, 2026-12-05: "push a microphone button and talk to it ... a smart model
/// that can accurately know what they're saying"), the desktop's `web/src/lib/dictation.ts`. Tap the mic: it records
/// (AAC in an .m4a) with a timer; tap again to stop, and `paragon-dictate` turns it into words (gpt-4o-transcribe told
/// our trade words and the conversation, then Claude fixes what it misheard). The words go into the box to read and
/// edit: dictation never sends. Cancel throws the recording away. Nothing is kept: the file is deleted as soon as it
/// is sent, and the server stores neither the audio nor the words. Never while a call is on.
@MainActor
@Observable
final class Dictation {
    enum State: Equatable { case idle, recording, working }
    static let maxSeconds = 180

    private(set) var state: State = .idle
    private(set) var seconds = 0

    private var recorder: AVAudioRecorder?
    private var timer: Timer?
    private var started = Date()
    private var file: URL?

    /// Starts recording. Hands back a sentence to show when it cannot.
    func start() async -> String? {
        guard state == .idle else { return nil }
        if CallManager.shared.active != nil { return "You're on a call. Voice to text works once the call ends." }
        let granted = await AVAudioApplication.requestRecordPermission()
        guard granted else { return "Paragon isn't allowed to use the microphone. Turn it on in Settings → Paragon → Microphone." }
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetooth])
            try session.setActive(true)
        } catch { return "The microphone couldn't start (\(error.localizedDescription))." }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("dictation-\(UUID().uuidString).m4a")
        let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
            AVSampleRateKey: 16_000,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 32_000,
            AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue,
        ]
        do {
            let r = try AVAudioRecorder(url: url, settings: settings)
            guard r.record(forDuration: TimeInterval(Self.maxSeconds)) else { throw APIError.server("The recorder didn't start.") }
            recorder = r; file = url
        } catch {
            try? session.setActive(false, options: .notifyOthersOnDeactivation)
            return "The microphone couldn't start (\(error.localizedDescription))."
        }
        started = Date(); seconds = 0; state = .recording
        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.state == .recording else { return }
                self.seconds = Int(Date().timeIntervalSince(self.started))
            }
        }
        return nil
    }

    /// Stops and turns it into words: `.success(text)`, or a sentence to show.
    func finish(thread: String?, person: String?) async -> Result<String, Error> {
        guard state == .recording, let url = file else { return .success("") }
        // record(forDuration:) stops by itself at three minutes; whatever was recorded is kept.
        recorder?.stop(); stopTimer()
        recorder = nil; file = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        defer { try? FileManager.default.removeItem(at: url) }
        state = .working
        defer { state = .idle }
        guard let data = try? Data(contentsOf: url), data.count > 2_000 else {
            return .failure(APIError.server("Nothing heard. Wait a moment after tapping the mic, then speak."))
        }
        do { return .success(try await API.dictate(audio: data, thread: thread, person: person)) }
        catch { return .failure(error) }
    }

    func cancel() {
        guard state == .recording else { return }
        recorder?.stop(); recorder?.deleteRecording(); stopTimer()
        recorder = nil; file = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        state = .idle
    }

    private func stopTimer() { timer?.invalidate(); timer = nil }

    static func clock(_ s: Int) -> String { String(format: "%d:%02d", s / 60, s % 60) }
}
