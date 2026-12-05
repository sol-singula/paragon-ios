import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

/// The box at the bottom. The line it sends from is the server's
/// `send_label` ("Text as Solara Home · (385) 333-7711"), shown above it.
/// Photos, files and GIFs (founder, 2026-11-09) and an emoji button, as
/// the desktop's composer. Send never waits (founder, 2026-11-09): the
/// words and files go to the Outbox, which shows them in the thread at once
/// and uploads (to paragon-shared, sent as links) and sends behind it; the
/// box clears and stays open for the next one.
///
/// The words being typed live here, in the composer's own state (founder,
/// 2026-11-11: "when I'm typing on mobile it seems glitchy"): a keystroke
/// redraws this box only, never the conversation's timeline above it, and
/// the conversation's 6-second read can never touch what is typed. What is
/// typed is kept per conversation (`Drafts`), so leaving and coming back,
/// or restarting the app, finds it again; Send clears it.
struct Composer: View {
    /// Which conversation's draft this box holds ("thread:<id>").
    let draftKey: String
    let label: String?
    let blocked: String?
    /// "Text Rachel".
    var placeholder = "Text…"
    /// Opens Add promise for this conversation (founder, 2026-11-10: a
    /// promise or a follow up without a call first).
    var promise: (() -> Void)? = nil
    /// Focus the box when it appears (a conversation just started from the
    /// search's line picker, founder 2026-11-10).
    var autoFocus = false
    /// Words I typed are in the box (true) or it was sent or cleared (false):
    /// teammates see "Mason is typing" (the desktop's onTyping).
    var onTyping: ((Bool) -> Void)? = nil
    /// The conversation voice to text reads for names and words (owner, 2026-12-05); a personal line has no person.
    var dictateThread: String? = nil
    var dictatePerson: String? = nil
    /// Hands over the words and the picked files; it returns at once.
    let send: (String, [OutFile]) -> Void

    @FocusState private var focused: Bool
    @Environment(\.scenePhase) private var scenePhase
    @State private var draft = ""
    @State private var restored = false
    /// The draft as it came back: bringing it back is not typing.
    @State private var restoredDraft: String?
    @State private var files: [OutFile] = []
    @State private var picking = false
    @State private var picks: [PhotosPickerItem] = []
    @State private var importing = false
    @State private var importTypes: [UTType] = [.item]
    @State private var emoji = false
    @State private var error: String?
    @State private var dictation = Dictation()

    private static let maxFiles = 10
    private static let maxBytes = 15 * 1024 * 1024

    var body: some View {
        VStack(spacing: 0) {
            if blocked == nil, let label {
                // "Sends as Solara · Utah", centred over the composer.
                Text(Self.sendsAs(label)).font(.system(size: 11)).foregroundStyle(Theme.muted).lineLimit(1)
                    .frame(maxWidth: .infinity).padding(.horizontal, 12).padding(.top, 6).padding(.bottom, 5)
            }
            VStack(alignment: .leading, spacing: 6) {
                if let blocked {
                    HStack(spacing: 6) {
                        Image(systemName: "lock.fill").font(.system(size: 11))
                        Text(blocked).font(.meta)
                    }
                    .foregroundStyle(Theme.muted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 6)
                } else {
                    if let error { Text(error).font(.system(size: 11)).foregroundStyle(Theme.rose).lineLimit(2) }
                    if !files.isEmpty { tray }
                    if dictation.state != .idle { listening }
                    HStack(alignment: .bottom, spacing: 6) {
                        // One + for what is used now and then (owner, 2026-12-05: "very complicated and compact ...
                        // a lot of buttons"): photos, files, GIF, emoji, promise. The box, the mic and Send stay.
                        plusMenu
                        TextField("", text: $draft, prompt: Text(placeholder).foregroundStyle(Theme.muted), axis: .vertical)
                            // One line until you type, then it grows to 8 and scrolls (founder, 2026-11-10).
                            .lineLimit(1...8)
                            .font(.ui).foregroundStyle(Theme.text)
                            .focused($focused)
                            .padding(.horizontal, 12).padding(.vertical, 8)
                            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Theme.input))
                            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(focused ? Theme.teal.opacity(0.6) : Theme.inputBorder))
                        micButton
                        Button { go() } label: {
                            ZStack {
                                Circle().fill(canSend ? Theme.teal : Theme.hover).frame(width: 34, height: 34)
                                Image(systemName: "arrow.up").font(.system(size: 15, weight: .bold)).foregroundStyle(canSend ? Color.white : Theme.muted)
                            }
                            .padding(.bottom, 1)
                        }
                        .disabled(!canSend)
                        .accessibilityLabel("Send")
                    }
                }
            }
            .padding(.horizontal, 10).padding(.top, 7).padding(.bottom, 8)
            .background(Theme.panel.ignoresSafeArea(edges: .bottom))
            .overlay(alignment: .top) { Rectangle().fill(Theme.border).frame(height: 1) }
        }
        // The draft: back as it was when the box appears, kept on every
        // change (memory now, the disk a moment after the typing stops).
        .onAppear {
            if !restored { restored = true; let d = Drafts.shared.get(draftKey); restoredDraft = d; draft = d }
        }
        .onChange(of: draft) { _, v in
            if restored { Drafts.shared.set(draftKey, v) }
            if let r = restoredDraft, v == r { restoredDraft = nil; return }
            restoredDraft = nil
            onTyping?(!v.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .onDisappear { Drafts.shared.flush(); onTyping?(false); dictation.cancel() }
        .onChange(of: scenePhase) { _, p in if p != .active { Drafts.shared.flush() } }
        .onChange(of: autoFocus, initial: true) { _, on in
            guard on else { return }
            Task { try? await Task.sleep(for: .milliseconds(450)); focused = true }
        }
        .photosPicker(isPresented: $picking, selection: $picks, maxSelectionCount: max(1, Self.maxFiles - files.count), matching: .any(of: [.images, .videos]))
        .onChange(of: picks) { _, items in
            guard !items.isEmpty else { return }
            picks = []
            for item in items { Task { await addPhoto(item) } }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: importTypes, allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { for u in urls.prefix(Self.maxFiles - files.count) { addFile(u) } }
        }
    }

    private var plusMenu: some View {
        Menu {
            Button { picking = true } label: { Label("Photos", systemImage: "photo.on.rectangle") }
                .disabled(files.count >= Self.maxFiles)
            Button { importTypes = [.item]; importing = true } label: { Label("Files", systemImage: "doc") }
                .disabled(files.count >= Self.maxFiles)
            Button { importTypes = [.gif]; importing = true } label: { Label("GIF", systemImage: "sparkles.rectangle.stack") }
                .disabled(files.count >= Self.maxFiles)
            Button { emoji = true } label: { Label("Emoji", systemImage: "face.smiling") }
            if let promise {
                Divider()
                Button(action: promise) { Label("Add a promise or follow up", systemImage: "hand.raised") }
            }
        } label: {
            Image(systemName: "plus").font(.system(size: 17, weight: .semibold))
                .foregroundStyle(emoji ? Theme.teal : Theme.muted)
                .frame(width: 34, height: 34)
                .background(Circle().fill(Theme.hover))
                .padding(.bottom, 1)
        }
        .accessibilityLabel("More: photos, files, GIF, emoji, promise")
        .popover(isPresented: $emoji) {
            EmojiGrid(emoji: EmojiGrid.texting) { draft += $0 }
                .padding(10)
                .presentationCompactAdaptation(.popover)
        }
    }

    /// Voice to text: tap, talk, tap again. The words land in the box; nothing is sent by itself.
    private var micButton: some View {
        Button {
            switch dictation.state {
            case .idle:
                focused = false
                Task { if let why = await dictation.start() { error = why } else { error = nil } }
            case .recording: finishDictation()
            case .working: break
            }
        } label: {
            Group {
                switch dictation.state {
                case .recording:
                    HStack(spacing: 4) {
                        Image(systemName: "stop.fill").font(.system(size: 10, weight: .bold))
                        Text(Dictation.clock(dictation.seconds)).font(.system(size: 12, weight: .semibold)).monospacedDigit()
                    }
                    .foregroundStyle(.white).padding(.horizontal, 10).frame(height: 34)
                    .background(Capsule().fill(Theme.rose))
                case .working:
                    ProgressView().tint(Theme.teal).frame(width: 34, height: 34).background(Circle().fill(Theme.hover))
                case .idle:
                    Image(systemName: "mic").font(.system(size: 16)).foregroundStyle(Theme.muted)
                        .frame(width: 34, height: 34).background(Circle().fill(Theme.hover))
                }
            }
            .padding(.bottom, 1)
        }
        .disabled(dictation.state == .working)
        .accessibilityLabel(dictation.state == .recording ? "Stop recording" : "Voice to text")
    }

    private var listening: some View {
        HStack(spacing: 8) {
            if dictation.state == .recording {
                Circle().fill(Theme.rose).frame(width: 8, height: 8)
                Text("Listening").font(.meta.weight(.semibold)).foregroundStyle(Theme.text)
                Text(Dictation.clock(dictation.seconds)).font(.meta).monospacedDigit().foregroundStyle(Theme.muted)
                Spacer()
                Button("Cancel") { dictation.cancel() }.font(.meta).foregroundStyle(Theme.muted)
                Button("Done") { finishDictation() }.font(.meta.weight(.semibold)).foregroundStyle(Theme.teal)
            } else {
                ProgressView().controlSize(.small).tint(Theme.teal)
                Text("Turning it into text…").font(.meta).foregroundStyle(Theme.muted)
                Spacer()
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.hover))
    }

    private func finishDictation() {
        Task {
            switch await dictation.finish(thread: dictateThread, person: dictatePerson) {
            case .success(let said):
                guard !said.isEmpty else { error = "Nothing heard. Try again a little closer to the phone."; return }
                // At the end of what is typed (SwiftUI's TextField gives no cursor), with a space between.
                let sep = draft.isEmpty || draft.hasSuffix(" ") || draft.hasSuffix("\n") ? "" : " "
                draft += sep + said
                error = nil
                focused = true
            case .failure(let e):
                error = e.localizedDescription
            }
        }
    }

    private var tray: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(files) { f in
                    ZStack(alignment: .topTrailing) {
                        Group {
                            if let p = f.preview { Image(uiImage: p).resizable().scaledToFill() }
                            else {
                                VStack(spacing: 4) {
                                    Image(systemName: "doc.fill").foregroundStyle(Theme.secondary)
                                    Text(f.name).font(.system(size: 9)).foregroundStyle(Theme.muted).lineLimit(2).multilineTextAlignment(.center)
                                }.padding(4)
                            }
                        }
                        .frame(width: 64, height: 64)
                        .background(Theme.hover)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                        Button { files.removeAll { $0.id == f.id } } label: {
                            Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(.white)
                                .frame(width: 18, height: 18).background(Circle().fill(.black.opacity(0.65)))
                        }
                        .padding(3)
                        .accessibilityLabel("Remove")
                    }
                }
            }
        }
    }

    /// The empty box reads "Message".
    static func placeholder(for name: String?, named: Bool = true) -> String {
        // Plain, like the desktop's (founder, 2026-11-09: no suggested wording).
        "Message"
    }

    /// The server's "Text as Solara · Utah" read as "Sends as Solara · Utah".
    static func sendsAs(_ label: String) -> String {
        for p in ["Text as ", "Texts as ", "Sending as "] where label.hasPrefix(p) {
            return "Sends as " + label.dropFirst(p.count)
        }
        return label
    }

    private var canSend: Bool {
        !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !files.isEmpty
    }

    /// Out of the box and into the thread, and the box is ready again. The
    /// keyboard stays up.
    private func go() {
        guard canSend else { return }
        let body = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        let out = files
        draft = ""; files = []; error = nil; emoji = false
        Drafts.shared.clear(draftKey)
        send(body, out)
    }

    // MARK: Picking

    private func addPhoto(_ item: PhotosPickerItem) async {
        guard var data = try? await item.loadTransferable(type: Data.self) else { error = "That photo couldn't be read."; return }
        let t = item.supportedContentTypes.first
        var mime = FileKind.sniff(data) ?? FileKind.mime(for: t)
        var ext = UTType(mimeType: mime)?.preferredFilenameExtension ?? t?.preferredFilenameExtension ?? "bin"
        // A customer's phone may not open a HEIC: it goes as a JPEG.
        if mime == "image/heic" || mime == "image/heif", let img = UIImage(data: data), let jpg = img.jpegData(compressionQuality: 0.85) {
            data = jpg; mime = "image/jpeg"; ext = "jpg"
        }
        let stamp = Int(Date().timeIntervalSince1970)
        let kind = mime.hasPrefix("video") ? "video" : "photo"
        add(data: data, name: "\(kind)-\(stamp)-\(Int.random(in: 100...999)).\(ext)", type: mime)
    }

    private func addFile(_ url: URL) {
        let open = url.startAccessingSecurityScopedResource()
        defer { if open { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else { error = "\(url.lastPathComponent) couldn't be read."; return }
        let mime = FileKind.mime(for: UTType(filenameExtension: url.pathExtension)) == "application/octet-stream"
            ? (FileKind.sniff(data) ?? "application/octet-stream") : FileKind.mime(for: UTType(filenameExtension: url.pathExtension))
        add(data: data, name: url.lastPathComponent, type: mime)
    }

    /// Held until Send; the Outbox uploads it with the text.
    private func add(data: Data, name: String, type: String) {
        guard files.count < Self.maxFiles else { return }
        guard data.count <= Self.maxBytes else { error = "\(name) is over 15 MB."; return }
        let preview = type.hasPrefix("image") ? UIImage(data: data) : nil
        files.append(OutFile(name: name, type: type, data: data, preview: preview))
        error = nil
    }
}

/// What was typed and not sent, per conversation (founder, 2026-11-11: "if
/// I leave the conversation and come back, what I typed is gone"). In
/// memory at once, in UserDefaults half a second after the last change (and
/// at once when the box goes away or the app leaves the front), so it
/// survives a restart. Sending clears it. Thread-safe, so a view's init or
/// body can read it from anywhere.
final class Drafts: @unchecked Sendable {
    static let shared = Drafts()
    private static let storeKey = "paragon.drafts.v1"
    private let lock = NSLock()
    private var map: [String: String]
    private var pending: DispatchWorkItem?

    private init() {
        map = (UserDefaults.standard.dictionary(forKey: Self.storeKey) as? [String: String]) ?? [:]
    }

    /// "thread:<id>", or "person:<id>" before the conversation has a thread.
    static func key(thread: String?, person: String?) -> String {
        if let thread { return "thread:\(thread)" }
        return "person:\(person ?? "")"
    }

    func get(_ key: String) -> String {
        lock.lock(); defer { lock.unlock() }
        return map[key] ?? ""
    }

    func set(_ key: String, _ text: String) {
        lock.lock()
        let empty = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let changed = empty ? map.removeValue(forKey: key) != nil : map.updateValue(text, forKey: key) != text
        lock.unlock()
        guard changed else { return }
        schedule()
    }

    func clear(_ key: String) {
        lock.lock()
        let had = map.removeValue(forKey: key) != nil
        lock.unlock()
        if had { flush() }
    }

    /// Onto the disk now.
    func flush() {
        lock.lock()
        pending?.cancel(); pending = nil
        let snapshot = map
        lock.unlock()
        UserDefaults.standard.set(snapshot, forKey: Self.storeKey)
    }

    private func schedule() {
        let work = DispatchWorkItem { [weak self] in self?.flush() }
        lock.lock()
        pending?.cancel(); pending = work
        lock.unlock()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
    }
}

/// A grid of emoji; tapping one hands it back.
struct EmojiGrid: View {
    let emoji: [String]
    let pick: (String) -> Void

    static let texting = ["👍", "🙏", "😊", "😂", "❤️", "🎉", "👏", "🔥", "✅", "👋", "😀", "😉",
                          "🙂", "😅", "🤝", "💪", "🏠", "🪟", "☀️", "📅", "⏰", "📞", "👀", "💯"]
    static let quick = ["👍", "❤️", "😂", "🎉", "🙏", "🔥", "👀", "✅"]
    static let all = ["👍", "👎", "❤️", "😂", "🤣", "😊", "😍", "🥳", "🎉", "🙏", "🔥", "👀", "✅", "❌", "💯", "🙌",
                      "👏", "💪", "🤝", "👋", "😮", "😢", "😡", "🤔", "😅", "😬", "🙄", "😴", "🤯", "😎", "🤩", "😇",
                      "💰", "🏠", "🪟", "☀️", "⚡", "📞", "📅", "⏰", "🚀", "🎯", "⭐", "🏆", "🍕", "☕", "🍻", "❓"]

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(38), spacing: 2), count: 6), spacing: 2) {
            ForEach(emoji, id: \.self) { e in
                Button { pick(e) } label: { Text(e).font(.system(size: 24)).frame(width: 38, height: 38) }
                    .buttonStyle(.plain)
            }
        }
    }
}
