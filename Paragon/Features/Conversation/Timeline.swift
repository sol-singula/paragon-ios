import SwiftUI
import AVKit

/// A conversation's events, oldest at the top, as the desktop draws them:
/// their texts on the left on the surface colour, ours on the right in teal,
/// Atlas's in violet with its ring, calls as a line across the middle.
struct TimelineList: View {
    let events: [TimelineEvent]
    var scrollKey: Int = 0
    /// Ours on the way out (the Outbox), after everything else.
    var pending: [Outbox.Item] = []
    /// Hold a text to react (founder, 2026-11-11): the reaction goes out as a
    /// text through the Outbox, the same as a reply. Nil when we can't send.
    var react: ((TimelineEvent, String) -> Void)? = nil
    @State private var viewing: ViewedImage?
    /// At (or within a thumb of) the bottom: new things keep us there.
    @State private var pinned = true
    /// Just opened (owner, 2026-11-24: "still makes me scroll up sometimes to see messages when i open a
    /// conversation"): until then, or until a finger touches the list, anything that grows the content (a photo
    /// loading, older texts arriving, a banner above) keeps the last message in view.
    @State private var stickUntil = Date.distantPast
    @State private var contentHeight: CGFloat = 0

    private static let bottomID = "timeline-bottom"
    private static let space = "timeline"

    var body: some View {
        GeometryReader { outer in
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 0) {
                        // Rows measured up front (a plain VStack) for any normal conversation: a lazy list starts on
                        // estimated heights and then shrinks under the reader, which left the view below the texts
                        // ("makes me scroll up to see messages", owner 2026-11-24 and 2026-12-03). Only a very long
                        // history keeps the lazy list.
                        Group {
                            if events.count <= 300 { VStack(spacing: 6) { rows } } else { LazyVStack(spacing: 6) { rows } }
                        }
                        .padding(.horizontal, 12).padding(.top, 10).padding(.bottom, 12)
                        // The bottom mark sits under the padding, so "at the
                        // bottom" shows the last message whole, never a sliver
                        // under the composer.
                        Color.clear.frame(height: 1).id(Self.bottomID)
                            .background(GeometryReader { g in
                                Color.clear.preference(key: TimelineBottomY.self, value: g.frame(in: .named(Self.space)).maxY)
                            })
                    }
                    .background(GeometryReader { g in
                        Color.clear.preference(key: TimelineContentHeight.self, value: g.size.height)
                    })
                }
                .coordinateSpace(name: Self.space)
                .defaultScrollAnchor(.bottom)
                .scrollDismissesKeyboard(.interactively)
                .onPreferenceChange(TimelineBottomY.self) { y in
                    // How far below the viewport the last message ends. While the content is still growing after an
                    // open, a far bottom is the growth, not the reader scrolling up: stay pinned.
                    let near = y - outer.size.height < 90
                    if Date() < stickUntil { if !pinned { pinned = true }; return }
                    if near != pinned { pinned = near }
                }
                // The content grew (a photo loaded, history arrived, a row found its real height): whoever was at
                // the bottom, or just opened the conversation, stays there.
                .onPreferenceChange(TimelineContentHeight.self) { h in
                    // Grew or shrank: either way whoever was at the bottom (or just opened it) is put back on the
                    // last message. Shrinking used to leave the view past the end, on empty space.
                    let changed = abs(h - contentHeight) > 0.5
                    contentHeight = h
                    if changed && (pinned || Date() < stickUntil) { proxy.scrollTo(Self.bottomID, anchor: .bottom) }
                }
                // A finger on the list ends the after-open stick, so reading back is never yanked down.
                .simultaneousGesture(DragGesture(minimumDistance: 4).onChanged { _ in
                    if Date() < stickUntil { stickUntil = .distantPast }
                })
                .onAppear { stickUntil = Date().addingTimeInterval(3); settle(proxy) }
                // Always at the bottom (founder, 2026-11-09 and 2026-11-11:
                // "sometimes it's even hiding a message"): on open, and again
                // as the lazy rows find their heights.
                .onChange(of: events.first?.id) { _, _ in stickUntil = Date().addingTimeInterval(3); settle(proxy) }
                // Something new: stay at the bottom if we were there, or if
                // it is ours.
                .onChange(of: events.last?.id) { _, _ in
                    if pinned || events.last?.isIn == false { settle(proxy, quick: true) }
                }
                .onChange(of: pending.count) { old, new in if new > old { settle(proxy, quick: true) } }
                .onChange(of: scrollKey) { _, _ in settle(proxy, quick: true) }
                // The keyboard coming up, or the composer growing a line: the
                // view gets shorter; whoever was at the bottom stays there.
                .onChange(of: outer.size.height) { old, new in
                    if (pinned || Date() < stickUntil) && new != old { settle(proxy, quick: true) }
                }
                .onChange(of: KeyboardWatcher.shared.visible) { _, up in
                    if up && pinned { settle(proxy, quick: true) }
                }
            }
        }
        .fullScreenCover(item: $viewing) { v in ImageViewer(url: v.url) }
    }

    @ViewBuilder private var rows: some View {
        ForEach(Array(events.enumerated()), id: \.element.id) { i, e in
            if showDay(i) { DayDivider(at: e.at) }
            if e.isCall { CallRow(e: e) }
            else if let r = Reactions.parse(e.body) { ReactionLine(e: e, reaction: r) }
            else {
                TextBubble(e: e, showFace: showFace(i) && !(i == events.count - 1 && !pending.isEmpty),
                           open: { viewing = ViewedImage(url: $0) }, react: react)
            }
        }
        if !pending.isEmpty && !lastIsToday { DayDivider(at: ISO8601DateFormatter().string(from: Date())) }
        ForEach(Array(pending.enumerated()), id: \.element.id) { i, p in
            PendingBubble(item: p, showFace: i == pending.count - 1)
        }
    }

    /// To the bottom now and again as the lazy rows settle (estimated
    /// heights become real ones, a keyboard finishes its animation). No
    /// animation: an animated scroll to a lazy row lands short.
    private func settle(_ proxy: ScrollViewProxy, quick: Bool = false) {
        proxy.scrollTo(Self.bottomID, anchor: .bottom)
        Task { @MainActor in
            for ms in quick ? [60, 250, 500] : [30, 120, 300, 600, 1000, 1600] {
                try? await Task.sleep(for: .milliseconds(ms))
                proxy.scrollTo(Self.bottomID, anchor: .bottom)
            }
        }
    }

    /// Who sent a text of ours: Atlas, or the teammate's name.
    private func sender(_ i: Int) -> String? {
        guard events.indices.contains(i) else { return nil }
        let e = events[i]
        guard !e.isCall, !e.isIn else { return nil }
        return e.atlas == true ? "Atlas" : (e.by?.isEmpty == false ? e.by! : "Sent from Quo")
    }

    /// A face beside the last of a run of texts from the same sender.
    private func showFace(_ i: Int) -> Bool {
        guard let s = sender(i) else { return false }
        guard sender(i + 1) == s, let a = Stamp.date(events[i].at), let b = Stamp.date(events[i + 1].at) else { return true }
        return !Calendar.current.isDate(a, inSameDayAs: b)
    }

    private var lastIsToday: Bool {
        guard let d = Stamp.date(events.last?.at) else { return false }
        return Calendar.current.isDateInToday(d)
    }

    private func showDay(_ i: Int) -> Bool {
        guard let d = Stamp.date(events[i].at) else { return false }
        guard i > 0, let p = Stamp.date(events[i - 1].at) else { return true }
        return !Calendar.current.isDate(d, inSameDayAs: p)
    }
}

private struct DayDivider: View {
    let at: String
    private static let f: DateFormatter = { let f = DateFormatter(); f.dateFormat = "EEEE, MMM d"; return f }()
    var body: some View {
        let d = Stamp.date(at)
        let label = d.map { Calendar.current.isDateInToday($0) ? "Today" : Calendar.current.isDateInYesterday($0) ? "Yesterday" : Self.f.string(from: $0) } ?? ""
        Text(label).font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.muted).padding(.vertical, 6)
    }
}

struct TextBubble: View {
    let e: TimelineEvent
    var showFace = false
    var open: (URL) -> Void = { _ in }
    /// Hold to react (sends a text, as the desktop's reactions do).
    var react: ((TimelineEvent, String) -> Void)? = nil

    @Environment(TeamStore.self) private var team
    /// The quick bar is up (hold the message).
    @State private var bar = false

    var body: some View {
        let ours = !e.isIn
        let atlas = e.atlas == true
        let hasText = e.body?.isEmpty == false
        let media = e.mediaItems
        HStack(alignment: .bottom, spacing: 5) {
            VStack(alignment: ours ? .trailing : .leading, spacing: 3) {
                VStack(alignment: .leading, spacing: 6) {
                    if hasText || media.isEmpty {
                        // No textSelection: holding the message is the reaction bar (Copy is on it).
                        Text(hasText ? Linkify.attributed(e.body!) : AttributedString("(no text)"))
                            .font(.ui)
                            .foregroundStyle(hasText ? Theme.text : Theme.muted)
                    }
                    ForEach(Array(media.enumerated()), id: \.offset) { _, m in
                        if let s = m.url, let u = URL(string: s) {
                            if m.isImage {
                                // A photo they texted (or we sent): tap for the whole of it.
                                Button { open(u) } label: {
                                    RemoteImage(url: u, fill: true)
                                        .frame(width: 200, height: 200)
                                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Photo. Tap to view.")
                            } else {
                                MediaAttachment(item: m, url: u)
                            }
                        }
                    }
                }
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(bubble.fill(failed ? Theme.rose.opacity(0.22) : ours ? (atlas ? Theme.atlasBubble : Theme.outBubble) : Theme.inBubble))
                .overlay(bubble.stroke(failed ? Theme.rose.opacity(0.7) : Color.clear, lineWidth: 1))
                .contentShape(bubble)
                // Hold to react (founder, 2026-11-11: "react with emojis by holding down on a message on
                // ios just like we can hover over a message on desktop"): the desktop's quick bar, over
                // the message, with Copy at the end. Tap the message, pick one, or wait to close it.
                .scaleEffect(bar ? 1.03 : 1)
                .onTapGesture { if bar { withAnimation(.spring(duration: 0.25)) { bar = false } } }
                .onLongPressGesture(minimumDuration: 0.35) {
                    // A photo with no words can be reacted to as well (founder, 2026-11-17).
                    guard hasText || media.contains(where: { $0.isImage }) else { return }
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) { bar = true }
                }
                .overlay(alignment: ours ? .topTrailing : .topLeading) {
                    if bar {
                        ReactBar(canReact: react != nil, pick: { emoji in
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            withAnimation(.spring(duration: 0.25)) { bar = false }
                            react?(e, emoji)
                        }, copy: {
                            UIPasteboard.general.string = e.body
                            UINotificationFeedbackGenerator().notificationOccurred(.success)
                            withAnimation(.spring(duration: 0.25)) { bar = false }
                        })
                        .offset(y: -50)
                        .transition(.scale(scale: 0.6, anchor: ours ? .bottomTrailing : .bottomLeading).combined(with: .opacity))
                        .task {
                            try? await Task.sleep(for: .seconds(5))
                            withAnimation(.spring(duration: 0.25)) { bar = false }
                        }
                    }
                }
                HStack(spacing: 4) {
                    if atlas { AtlasRing(size: 10) }
                    if failed { FaultChip(fault: e.failure?.fault ?? "unknown") }
                    Text(meta).font(.system(size: 11)).foregroundStyle(failed ? Theme.rose : Theme.muted)
                }
                .padding(.horizontal, 2)
                if failed {
                    // Why it did not deliver and what to do (owner, 2026-12-14).
                    VStack(alignment: .trailing, spacing: 1) {
                        Text(e.failure?.reason ?? "The carrier did not deliver it")
                            .font(.system(size: 11)).foregroundStyle(Theme.text)
                        if let fix = e.failure?.fix {
                            Text(fix).font(.system(size: 11)).foregroundStyle(Theme.muted)
                        }
                        if let code = e.failure?.code {
                            Text("Carrier error \(code)").font(.system(size: 10)).foregroundStyle(Theme.muted.opacity(0.8))
                        }
                    }
                    .multilineTextAlignment(.trailing)
                    .padding(.horizontal, 2)
                }
            }
            if ours {
                // What we sent: the sender's face beside it (Atlas's for Atlas).
                Group {
                    if showFace {
                        if atlas { AtlasFace(size: 20) }
                        else if let m = team.member(named: e.by) { MemberFace(id: m.id, name: m.name, url: m.photoUrl, size: 20, showPresence: false) }
                        else { Face(name: e.by?.isEmpty == false ? e.by! : "Sent from Quo", url: nil, size: 20) }
                    } else {
                        Color.clear
                    }
                }
                .frame(width: 20, height: 20)
                .padding(.bottom, 19)
            }
        }
        .frame(maxWidth: .infinity, alignment: ours ? .trailing : .leading)
        .padding(ours ? .leading : .trailing, ours ? 40 : 56)
        .zIndex(bar ? 1 : 0)
    }

    /// Rounded 16 with the corner nearest the sender small, as a text
    /// thread draws it.
    private var bubble: UnevenRoundedRectangle {
        let big: CGFloat = 16, small: CGFloat = 5
        return e.isIn
            ? UnevenRoundedRectangle(topLeadingRadius: big, bottomLeadingRadius: small, bottomTrailingRadius: big, topTrailingRadius: big, style: .continuous)
            : UnevenRoundedRectangle(topLeadingRadius: big, bottomLeadingRadius: big, bottomTrailingRadius: small, topTrailingRadius: big, style: .continuous)
    }

    private var failed: Bool { !e.isIn && ["failed", "undelivered"].contains(e.status ?? "") }

    private var meta: String {
        // "9:14 am · Mason": the time, then who sent it.
        var parts = [Stamp.exact(e.at)]
        if !e.isIn {
            if e.atlas == true { parts.append("Atlas") }
            else if e.automated == true { parts.append("Automated") }
            else if let by = e.by, !by.isEmpty { parts.append(by.split(separator: " ").first.map(String.init) ?? by) }
        }
        if let via = e.via, !via.isEmpty { parts.append("via \(via)") }
        if failed { parts.append("Not delivered") }
        return parts.joined(separator: " · ")
    }
}

/// Whose side an undelivered text is on: amber "Their side" (their phone or number), rose "Our side" (our carrier,
/// line or message), grey "Unknown".
struct FaultChip: View {
    let fault: String
    var body: some View {
        let (label, color): (String, Color) = fault == "theirs" ? ("THEIR SIDE", Theme.amber)
            : fault == "ours" ? ("OUR SIDE", Theme.rose) : ("UNKNOWN", Theme.muted)
        Text(label).font(.system(size: 9, weight: .bold)).tracking(0.4)
            .foregroundStyle(color)
            .padding(.horizontal, 5).padding(.vertical, 1.5)
            .background(color.opacity(0.15), in: RoundedRectangle(cornerRadius: 4))
            .overlay(RoundedRectangle(cornerRadius: 4).stroke(color.opacity(0.4), lineWidth: 1))
    }
}

/// A text of ours that is still on its way: shown the moment Send is
/// pressed with the local pictures and our face, "Sending…" under it; the
/// usual time and name once it went; rose with "Not sent · Tap to retry"
/// and the reason when it didn't. Delete is in its menu.
struct PendingBubble: View {
    let item: Outbox.Item
    var showFace = true

    @Environment(Session.self) private var session
    @Environment(TeamStore.self) private var team
    @State private var confirmDelete = false

    var body: some View {
        let failed = item.isFailed
        HStack(alignment: .bottom, spacing: 5) {
            VStack(alignment: .trailing, spacing: 3) {
                VStack(alignment: .leading, spacing: 6) {
                    if let r = Reactions.parse(item.body) {
                        // A reaction on its way: the emoji and what it answers.
                        Text("\(r.emoji) to \u{201C}\(Reactions.short(r.quote))\u{201D}").font(.ui).foregroundStyle(Theme.text)
                    } else if !item.body.isEmpty {
                        Text(Linkify.attributed(item.body)).font(.ui).foregroundStyle(Theme.text).textSelection(.enabled)
                    }
                    ForEach(item.files) { f in
                        if let img = f.preview {
                            Image(uiImage: img).resizable().scaledToFill()
                                .frame(width: 200, height: 200)
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        } else {
                            Label(f.name, systemImage: "paperclip").font(.meta).foregroundStyle(Theme.cyan).lineLimit(1)
                        }
                    }
                }
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(bubble.fill(failed ? Theme.rose.opacity(0.22) : Theme.outBubble))
                .overlay(bubble.stroke(failed ? Theme.rose.opacity(0.7) : Color.clear, lineWidth: 1))
                .contentShape(Rectangle())
                .onTapGesture { if failed { Outbox.shared.retry(item) } }
                .contextMenu {
                    if failed {
                        Button { Outbox.shared.retry(item) } label: { Label("Retry", systemImage: "arrow.clockwise") }
                    }
                    if !item.body.isEmpty {
                        Button { UIPasteboard.general.string = item.body } label: { Label("Copy text", systemImage: "doc.on.doc") }
                    }
                    if failed {
                        Button(role: .destructive) { confirmDelete = true } label: { Label("Delete", systemImage: "trash") }
                    }
                }
                .confirmationDialog("Delete this text?", isPresented: $confirmDelete, titleVisibility: .visible) {
                    Button("Delete", role: .destructive) { Outbox.shared.delete(item) }
                } message: { Text("It was never sent.") }
                VStack(alignment: .trailing, spacing: 1) {
                    Text(meta).font(.system(size: 11)).foregroundStyle(failed ? Theme.rose : Theme.muted)
                    if let r = item.reason {
                        Text(r).font(.system(size: 11)).foregroundStyle(Theme.rose.opacity(0.85))
                            .multilineTextAlignment(.trailing).lineLimit(3)
                    }
                }
                .padding(.horizontal, 2)
                .onTapGesture { if failed { Outbox.shared.retry(item) } }
            }
            Group {
                if showFace, let me = session.me {
                    if let m = team.byId[me.id] { MemberFace(id: m.id, name: m.name, url: m.photoUrl, size: 20, showPresence: false) }
                    else { Face(name: me.name, url: nil, size: 20) }
                } else {
                    Color.clear
                }
            }
            .frame(width: 20, height: 20)
            .padding(.bottom, 19)
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .padding(.leading, 40)
        .accessibilityElement(children: .combine)
        .accessibilityHint(failed ? "Not sent. Double tap to try again." : "")
    }

    private var bubble: UnevenRoundedRectangle {
        UnevenRoundedRectangle(topLeadingRadius: 16, bottomLeadingRadius: 16, bottomTrailingRadius: 5, topTrailingRadius: 16, style: .continuous)
    }

    private var meta: String {
        switch item.state {
        case .queued, .sending: return "Sending…"
        case .sent(_, let at): return [Stamp.exact(at), session.me?.first].compactMap { $0 }.joined(separator: " · ")
        case .failed: return "Not sent · Tap to retry"
        }
    }
}

struct CallRow: View {
    let e: TimelineEvent
    @State private var transcriptOpen = false
    @Environment(TeamStore.self) private var team

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                // Who took or made it, by their face.
                if let m = team.member(named: e.by) { MemberFace(id: m.id, name: m.name, url: m.photoUrl, size: 18, showPresence: false) }
                Image(systemName: icon).font(.system(size: 12, weight: .semibold)).foregroundStyle(color)
                Text(title).font(.metaMedium).foregroundStyle(color == Theme.rose ? Theme.rose : Theme.secondary)
                Text(Stamp.exact(e.at)).font(.meta).foregroundStyle(Theme.muted)
            }
            .padding(.horizontal, 12).padding(.vertical, 6)
            .background(Capsule().fill(Theme.card))
            .overlay(Capsule().strokeBorder(Theme.border))

            if let s = e.summary, !s.isEmpty {
                HStack(alignment: .top, spacing: 8) {
                    AtlasRing(size: 12).padding(.top, 3)
                    Text(s).font(.meta).foregroundStyle(Theme.secondary).textSelection(.enabled)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 10).fill(Theme.violet.opacity(0.07)))
            }
            if let t = e.transcript, !t.isEmpty {
                Button { withAnimation(.snappy) { transcriptOpen.toggle() } } label: {
                    HStack(spacing: 6) {
                        AtlasRing(size: 10)
                        Text(transcriptOpen ? "Hide transcript" : (e.voicemailUrl != nil ? "Voicemail transcript" : "Transcript"))
                            .font(.metaMedium).foregroundStyle(Theme.violet)
                    }
                }
                .buttonStyle(.plain)
                if transcriptOpen {
                    Text(t).font(.meta).foregroundStyle(Theme.secondary).textSelection(.enabled)
                        .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                        .card()
                }
            }
            // After a customer call (owner, 2026-11-13; "Popup 2", 2026-11-16):
            // Atlas's card that adds them to Nexus and books what was agreed.
            if e.answered == true { IntakeCard(callId: e.id, at: e.at) }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 4)
    }

    private var missed: Bool { e.isIn && e.answered != true }
    private var icon: String {
        if e.voicemailUrl != nil { return "recordingtape" }
        if missed { return "phone.down.fill" }
        return e.isIn ? "phone.arrow.down.left.fill" : "phone.arrow.up.right.fill"
    }
    private var color: Color { missed ? Theme.rose : Theme.cyan }
    private var title: String {
        if e.voicemailUrl != nil { return "Voicemail" }
        if missed { return "Missed call" }
        let d = Stamp.duration(e.duration)
        let who = e.by.map { " · \($0)" } ?? ""
        return (e.isIn ? "Call in" : "Call out") + (d.isEmpty ? "" : " · \(d)") + who
    }
}

private struct TimelineBottomY: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

private struct TimelineContentHeight: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

/// The quick bar a held message shows: the desktop's six reactions, then Copy.
/// A reaction is sent as a text (SMS has no reactions), the same as the desktop's.
struct ReactBar: View {
    var canReact: Bool
    var pick: (String) -> Void
    var copy: () -> Void

    var body: some View {
        HStack(spacing: 2) {
            if canReact {
                ForEach(Reactions.quick, id: \.self) { emoji in
                    Button { pick(emoji) } label: {
                        Text(emoji).font(.system(size: 24)).frame(width: 40, height: 40)
                    }
                    .buttonStyle(ReactKey())
                    .accessibilityLabel("React \(emoji)")
                }
                Rectangle().fill(Theme.border).frame(width: 1, height: 24).padding(.horizontal, 2)
            }
            Button(action: copy) {
                Image(systemName: "doc.on.doc").font(.system(size: 16, weight: .medium)).foregroundStyle(Theme.text)
                    .frame(width: 40, height: 40)
            }
            .buttonStyle(ReactKey())
            .accessibilityLabel("Copy text")
        }
        .padding(.horizontal, 6).padding(.vertical, 2)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(Theme.border.opacity(0.6), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.35), radius: 14, y: 6)
        .fixedSize()
    }
}

private struct ReactKey: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 1.35 : 1)
            .animation(.spring(response: 0.2, dampingFraction: 0.5), value: configuration.isPressed)
    }
}

/// Emoji reactions over SMS, the desktop's `lib/reactions.ts`. SMS has no
/// reactions: a phone (or Quo) sends one as a text quoting the message,
/// iPhone's `Liked “Sounds good”` or Android / Quo's `👍 to “Sounds good”`
/// (with odd spaces round the emoji). We read both, and send ours in the
/// Android / Quo form, which phones show as a reaction.
enum Reactions {
    struct Reaction: Hashable { let emoji: String; let quote: String; let removed: Bool }

    static let quick = ["👍", "❤️", "😂", "😮", "🙏", "👏"]

    private static let words: [String: String] = [
        "liked": "👍", "loved": "❤️", "laughed at": "😂", "emphasized": "‼️", "disliked": "👎", "questioned": "❓",
    ]

    private static func rx(_ p: String, _ ci: Bool = true) -> NSRegularExpression? {
        try? NSRegularExpression(pattern: p, options: ci ? [.caseInsensitive] : [])
    }
    private static let removedRx = rx(#"^removed an? (?:.{1,20}) from [“"]([\s\S]*?)[”"]?\s*$"#)
    private static let wordRx = rx(#"^(liked|loved|laughed at|emphasized|disliked|questioned)\s+[“"]([\s\S]*?)[”"]?\s*$"#)
    private static let reactedRx = rx(#"^reacted\s+(\S{1,8})\s+to\s+[“"]([\s\S]*?)[”"]?\s*$"#)
    private static let emojiRx = rx(#"^(\S{1,8})\s+to\s+[“"]([\s\S]*?)[”"]?\s*$"#, false)

    /// Hair, zero-width and no-break spaces read as plain spaces.
    private static func plain(_ s: String) -> String {
        var out = String.UnicodeScalarView()
        for u in s.unicodeScalars {
            let v = u.value
            let odd = (0x2000...0x200F).contains(v) || (0x2028...0x202F).contains(v) || (0x205F...0x206F).contains(v) || v == 0xFEFF || v == 0x00A0
            out.append(odd ? " " : u)
        }
        return String(out).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func groups(_ r: NSRegularExpression?, _ t: String) -> [String]? {
        guard let r else { return nil }
        let ns = t as NSString
        guard let m = r.firstMatch(in: t, range: NSRange(location: 0, length: ns.length)) else { return nil }
        return (1..<m.numberOfRanges).map { i in
            let rg = m.range(at: i)
            return rg.location == NSNotFound ? "" : ns.substring(with: rg)
        }
    }

    private static func isEmoji(_ s: String) -> Bool {
        s.unicodeScalars.contains { $0.properties.isEmojiPresentation || ($0.properties.isEmoji && $0.value >= 0x2000) }
    }

    static func parse(_ body: String?) -> Reaction? {
        let t = plain(body ?? "")
        // Every reaction quotes; most texts don't, and skip the patterns.
        guard !t.isEmpty, t.count < 400, t.contains("\u{201C}") || t.contains("\"") else { return nil }
        if let g = groups(removedRx, t) { return Reaction(emoji: "", quote: g[0].trimmingCharacters(in: .whitespaces), removed: true) }
        if let g = groups(wordRx, t), let e = words[g[0].lowercased()] { return Reaction(emoji: e, quote: g[1].trimmingCharacters(in: .whitespaces), removed: false) }
        if let g = groups(reactedRx, t) { return Reaction(emoji: g[0], quote: g[1].trimmingCharacters(in: .whitespaces), removed: false) }
        if let g = groups(emojiRx, t), isEmoji(g[0]) { return Reaction(emoji: g[0], quote: g[1].trimmingCharacters(in: .whitespaces), removed: false) }
        return nil
    }

    /// The text that carries our reaction; a long message is quoted in part.
    static func text(_ emoji: String, _ body: String) -> String {
        let flat = body.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let q = flat.count > 80 ? String(flat.prefix(77)) + "…" : flat
        return "\u{200A}\u{200B}\(emoji)\u{200B} to \u{201C}\u{200A}\(q)\u{200A}\u{201D} "
    }

    static func short(_ q: String) -> String { q.count > 60 ? String(q.prefix(60)) + "…" : q }
}

/// A reaction in the thread: one quiet line on the sender's side, "👍 They
/// reacted to “…” · 9:14 am" (the desktop's).
struct ReactionLine: View {
    let e: TimelineEvent
    let reaction: Reactions.Reaction

    var body: some View {
        let ours = !e.isIn
        let who = ours ? (e.by?.split(separator: " ").first.map(String.init) ?? "We") : "They"
        let what = reaction.removed ? "removed a reaction from" : "reacted to"
        HStack(spacing: 4) {
            if !reaction.emoji.isEmpty { Text(reaction.emoji).font(.system(size: 15)) }
            Text("\(who) \(what) \u{201C}\(Reactions.short(reaction.quote))\u{201D} · \(Stamp.exact(e.at))")
                .font(.system(size: 12)).foregroundStyle(Theme.muted).lineLimit(2)
        }
        .frame(maxWidth: .infinity, alignment: ours ? .trailing : .leading)
        .padding(.horizontal, 4).padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}


/// A video, voice note or file on a text (owner, 2026-12-04: "videos on paragon come through and just say attachment and
/// go to a link. i need to be able to view it in paragon, download etc"). A video opens full screen in the player; a voice
/// note plays in the same player; anything else opens. Every one can be saved or shared (downloaded first, under its name).
struct MediaAttachment: View {
    let item: MediaItem
    let url: URL
    @State private var playing = false
    @State private var file: URL?
    @State private var fetching = false

    private var type: String { (item.type ?? "").lowercased() }
    private var isVideo: Bool { type.hasPrefix("video") }
    private var isAudio: Bool { type.hasPrefix("audio") }
    private var label: String {
        if let n = item.name, !n.isEmpty { return n }
        if isVideo { return "Video" }
        if isAudio { return "Voice note" }
        if type == "application/pdf" { return "PDF" }
        if type.contains("vcard") { return "Contact card" }
        return "Attachment"
    }
    private var ext: String {
        let map = ["video/3gpp": "3gp", "video/mp4": "mp4", "video/quicktime": "mov", "audio/amr": "amr", "audio/mpeg": "mp3",
                   "audio/mp4": "m4a", "application/pdf": "pdf", "text/vcard": "vcf", "text/x-vcard": "vcf"]
        return map[type] ?? (url.pathExtension.isEmpty ? "bin" : url.pathExtension)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if isVideo || isAudio {
                Button { playing = true } label: {
                    HStack(spacing: 10) {
                        Image(systemName: isVideo ? "play.rectangle.fill" : "play.circle.fill").font(.system(size: 28))
                        Text(isVideo ? "Play video" : "Play voice note").font(.ui)
                    }
                    .foregroundStyle(.white)
                    .frame(width: 200, height: isVideo ? 120 : 52)
                    .background(Color.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isVideo ? "Video. Tap to play." : "Voice note. Tap to play.")
            } else {
                Link(destination: url) {
                    Label(label, systemImage: "doc.fill").font(.meta).foregroundStyle(Theme.cyan).lineLimit(1)
                }
            }
            HStack(spacing: 14) {
                if let f = file {
                    ShareLink(item: f) { Label("Save / Share", systemImage: "square.and.arrow.down").font(.meta) }
                } else {
                    Button { Task { await fetch() } } label: {
                        Label(fetching ? "Getting it…" : "Save / Share", systemImage: "square.and.arrow.down").font(.meta)
                    }
                    .disabled(fetching)
                }
                Link(destination: url) { Label("Open", systemImage: "arrow.up.right.square").font(.meta) }
            }
            .foregroundStyle(Theme.cyan)
        }
        .fullScreenCover(isPresented: $playing) { MediaPlayerSheet(url: url, close: { playing = false }) }
    }

    /// The file itself, under a readable name, so Share / Save to Files / Save Video get the file, not a link.
    private func fetch() async {
        fetching = true
        defer { fetching = false }
        guard let (data, _) = try? await URLSession.shared.data(from: url) else { return }
        let name = (item.name?.isEmpty == false ? item.name! : "\(label).\(ext)")
        let dest = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        try? FileManager.default.removeItem(at: dest)
        if (try? data.write(to: dest)) != nil { file = dest }
    }
}

/// Full screen player for a texted video or voice note; says so when iOS cannot play it.
private struct MediaPlayerSheet: View {
    let url: URL
    let close: () -> Void
    @State private var player: AVPlayer?
    @State private var failed = false

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.black.ignoresSafeArea()
            if failed {
                VStack(spacing: 12) {
                    Text("This one won't play here.").foregroundStyle(.white)
                    Link("Open it instead", destination: url).foregroundStyle(Theme.cyan)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let player {
                VideoPlayer(player: player).ignoresSafeArea()
            }
            Button(action: close) {
                Image(systemName: "xmark.circle.fill").font(.system(size: 30)).foregroundStyle(.white.opacity(0.85))
            }
            .padding(16)
            .accessibilityLabel("Close")
        }
        .task {
            let item = AVPlayerItem(url: url)
            let p = AVPlayer(playerItem: item)
            player = p
            p.play()
            for _ in 0..<40 {
                try? await Task.sleep(for: .milliseconds(250))
                if item.status == .readyToPlay { return }
                if item.status == .failed { failed = true; return }
            }
        }
        .onDisappear { player?.pause() }
    }
}

/// Links in a text open in the browser (owner, 2026-12-05: "make links in or outbound clickable"). The desktop's
/// `lib/linkify.tsx` rule: only an address starting with http(s):// or www. is a link, so a sentence's period never
/// makes one; the whole address shows, in cyan, underlined.
enum Linkify {
    private typealias FG = AttributeScopes.SwiftUIAttributes.ForegroundColorAttribute
    private static let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)

    static func attributed(_ body: String) -> AttributedString {
        var out = AttributedString(body)
        guard let det = detector else { return out }
        let ns = body as NSString
        for r in det.matches(in: body, range: NSRange(location: 0, length: ns.length)) {
            let shown = ns.substring(with: r.range).lowercased()
            guard shown.hasPrefix("http://") || shown.hasPrefix("https://") || shown.hasPrefix("www."),
                  let url = r.url, let range = Range(r.range, in: body), let ar = Range(range, in: out) else { continue }
            out[ar].link = url
            out[ar][FG.self] = Theme.cyan
            out[ar].underlineStyle = .single
        }
        return out
    }
}
