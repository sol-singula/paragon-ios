import SwiftUI

/// One channel: messages oldest at the top (earlier ones load as you scroll
/// up), each with its author's face, the composer at the bottom, the bell
/// in the corner. Read up to here while it is on screen.
struct ChannelView: View {
    let channelId: String

    @Environment(Session.self) private var session
    @Environment(\.scenePhase) private var phase
    @State private var model = TeamModel.shared
    @State private var msgs: [TeamMessage]?
    @State private var more = false
    @State private var loadingOlder = false
    @State private var replyTo: TeamMessage?
    @State private var editing: TeamMessage?
    @State private var viewing: ViewedImage?
    @State private var bellOpen = false
    @State private var atlasPosts: TeamAtlasPosts?
    @State private var atlasPostsOpen = false
    @State private var error: String?
    @State private var readMark: String?
    @State private var scrollKey = 0
    @State private var keepId: String?
    /// Something new arrived below while I was reading back.
    @State private var newBelow = false
    @State private var place = Place()
    @State private var outbox = TeamOutbox.shared

    private var channel: TeamChannel? { model.channel(channelId) }
    private var meId: String { session.me?.id ?? "" }

    var body: some View {
        VStack(spacing: 0) {
            if let e = error { ErrorBanner(message: e).padding(.horizontal, 12).padding(.top, 6) }
            if let msgs { list(shown(msgs)) } else { Spacer(); ProgressView().tint(Theme.muted); Spacer() }
            if let c = channel {
                TeamComposer(channel: c, meId: meId, replyTo: $replyTo) { scrollKey += 1 }
            }
        }
        .background(Theme.bg)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                VStack(spacing: 1) {
                    Text("# \(channel?.name ?? "")").font(.uiMedium).foregroundStyle(Theme.text).lineLimit(1)
                    let n = (channel?.members?.count ?? 0) + (channel?.atlasIn == true ? 1 : 0)
                    if n > 0 { Text("\(n) people\(channel?.atlasIn == true ? " · Atlas" : "")").font(.fig(11)).foregroundStyle(Theme.muted) }
                }
            }
            if atlasPosts?.canEdit == true {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { atlasPostsOpen = true } label: { Image(systemName: "gearshape").foregroundStyle(Theme.secondary) }
                        .accessibilityLabel("What Atlas posts here")
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button { bellOpen = true } label: { Image(systemName: bellIcon).foregroundStyle(Theme.secondary) }
                    .accessibilityLabel("Notifications for this channel")
            }
        }
        .sheet(isPresented: $bellOpen) { ChannelBellSheet(channelId: channelId).presentationDetents([.medium, .large]) }
        .sheet(isPresented: $atlasPostsOpen) {
            AtlasPostsSheet(channelId: channelId, channelName: channel?.name ?? "", posts: $atlasPosts)
                .presentationDetents([.medium, .large])
        }
        .task(id: channelId) { atlasPosts = try? await API.teamAtlasPosts(channel: channelId) }
        .sheet(item: $editing) { m in EditMessageSheet(message: m) { merge([$0]) } }
        .fullScreenCover(item: $viewing) { v in ImageViewer(url: v.url) }
        .task { readMark = channel?.lastReadAt; await poll() }
        .onChange(of: msgs?.last?.id) { _, _ in markRead() }
        .onChange(of: phase) { _, p in if p == .active { markRead() } }
    }

    private var bellIcon: String {
        guard let c = channel else { return "bell" }
        if c.quietOrMuted { return "bell.slash" }
        return c.prefs?.always == true ? "bell.badge" : "bell"
    }

    /// Where the list is, kept out of SwiftUI's state: it changes on every scrolled frame, and redrawing every
    /// message for that is what made the list stutter.
    private final class Place: @unchecked Sendable {
        /// At (or within a thumb of) the bottom: new things keep us there.
        var pinned = true
        /// Just opened: until then, or until a finger touches the list, the last message stays in view.
        var stickUntil = Date.distantPast
        var contentHeight: CGFloat = 0
        var bottomY: CGFloat = 0
        var settling: Task<Void, Never>?
        var sticking: Bool { Date() < stickUntil }
    }

    private static let bottomID = "team-bottom"
    private static let space = "team-list"

    /// The customer conversation's list (`TimelineList`), for a channel (owner, 2026-12-28: "scrolling is odd,
    /// sometimes it doesnt even scroll all the way to the bottom or cuts off texts"): rows measured up front, the
    /// bottom mark under the padding, unanimated moves repeated while the rows settle, and nobody reading back is moved.
    private func list(_ msgs: [TeamMessage]) -> some View {
        GeometryReader { outer in
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 0) {
                        Group {
                            if msgs.count <= 300 { VStack(alignment: .leading, spacing: 0) { rows(msgs) } }
                            else { LazyVStack(alignment: .leading, spacing: 0) { rows(msgs) } }
                        }
                        .padding(.top, 6).padding(.bottom, 10)
                        Color.clear.frame(height: 1).id(Self.bottomID)
                            .background(GeometryReader { g in
                                Color.clear.preference(key: TeamBottomY.self, value: g.frame(in: .named(Self.space)).maxY)
                            })
                    }
                    .background(GeometryReader { g in
                        Color.clear
                            .preference(key: TeamContentHeight.self, value: g.size.height)
                            .preference(key: TeamTopY.self, value: g.frame(in: .named(Self.space)).minY)
                    })
                }
                .coordinateSpace(name: Self.space)
                .defaultScrollAnchor(.bottom)
                .scrollDismissesKeyboard(.interactively)
                .onPreferenceChange(TeamBottomY.self) { y in
                    place.bottomY = y
                    // Still growing after an open: a far bottom is the growth, not the reader scrolling up.
                    place.pinned = place.sticking || y - outer.size.height < 90
                    if place.pinned && newBelow { newBelow = false }
                }
                .onPreferenceChange(TeamContentHeight.self) { h in
                    let changed = abs(h - place.contentHeight) > 0.5
                    place.contentHeight = h
                    if changed && keepId == nil && (place.pinned || place.sticking) { proxy.scrollTo(Self.bottomID, anchor: .bottom) }
                }
                // Earlier messages load when the reader reaches the top, never while the channel is opening.
                .onPreferenceChange(TeamTopY.self) { y in
                    if y > -40 && !place.sticking && !place.pinned && more && !loadingOlder { Task { @MainActor in await older() } }
                }
                // A finger on the list ends every move of ours, so reading back is never yanked down.
                .simultaneousGesture(DragGesture(minimumDistance: 4).onChanged { _ in
                    place.stickUntil = .distantPast
                    place.settling?.cancel()
                })
                .onAppear { place.stickUntil = Date().addingTimeInterval(3); settle(proxy) }
                .onChange(of: msgs.first?.id) { _, _ in
                    // Earlier messages arrived above: stay on the one that was first.
                    guard let k = keepId else { return }
                    proxy.scrollTo(k, anchor: .top)
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(40))
                        proxy.scrollTo(k, anchor: .top)
                        keepId = nil
                    }
                }
                // Something new: stay at the bottom if we were there or it is mine; else say so.
                .onChange(of: msgs.last?.id) { _, _ in
                    if place.pinned || place.sticking || msgs.last?.author == meId { settle(proxy, quick: true) } else { newBelow = true }
                }
                .onChange(of: outbox.items(channelId).count) { old, new in if new > old { settle(proxy, quick: true) } }
                .onChange(of: scrollKey) { _, _ in settle(proxy, quick: true) }
                // The keyboard, the composer growing a line, or a banner: whoever was at the bottom stays there.
                .onChange(of: outer.size.height) { old, _ in
                    if place.pinned || place.sticking || place.bottomY - old < 90 { settle(proxy, quick: true) }
                }
                .onChange(of: KeyboardWatcher.shared.visible) { _, up in
                    if up && place.pinned { settle(proxy, quick: true) }
                }
                .overlay(alignment: .bottom) {
                    if newBelow {
                        Button { newBelow = false; settle(proxy, quick: true) } label: {
                            Label("New messages", systemImage: "arrow.down").font(.metaMedium).foregroundStyle(Color.white)
                                .padding(.horizontal, 14).padding(.vertical, 8)
                                .background(Capsule().fill(Theme.teal))
                        }
                        .buttonStyle(.plain)
                        .padding(.bottom, 10)
                    }
                }
            }
        }
    }

    @ViewBuilder private func rows(_ msgs: [TeamMessage]) -> some View {
        if more {
            // Loads by itself at the top; the button is for a channel too short to scroll.
            HStack {
                Spacer()
                if loadingOlder { ProgressView().tint(Theme.muted) }
                else { Button("Show earlier messages") { Task { await older() } }.font(.meta).tint(Theme.secondary) }
                Spacer()
            }
            .frame(height: 40)
        } else if let c = channel {
            VStack(alignment: .leading, spacing: 3) {
                Text("This is the start of \(c.name).").font(.uiMedium).foregroundStyle(Theme.text)
                Text("\(c.about.map { "\($0). " } ?? "")Type @ to mention someone.").font(.meta).foregroundStyle(Theme.muted)
            }
            .padding(.horizontal, 16).padding(.top, 18).padding(.bottom, 12)
        }
        ForEach(Array(msgs.enumerated()), id: \.element.id) { i, m in
            let prev = i > 0 ? msgs[i - 1] : nil
            let newDay = prev.map { !sameDay($0.createdAt, m.createdAt) } ?? true
            let firstNew = isFirstNew(m, prev)
            VStack(alignment: .leading, spacing: 0) {
                if newDay { TeamDayDivider(at: m.createdAt) }
                if firstNew {
                    // The rose "New" line (the mockup's `.newline`).
                    HStack(spacing: 6) {
                        Rectangle().fill(Theme.rose.opacity(0.5)).frame(height: 1)
                        Text("New").font(.fig(11, weight: .semibold)).foregroundStyle(Theme.rose)
                        Rectangle().fill(Theme.rose.opacity(0.5)).frame(height: 1)
                    }
                    .padding(.horizontal, 14).padding(.vertical, 4)
                }
                TeamMessageRow(m: m, meId: meId, isFounder: session.me?.isFounder == true,
                               compact: !newDay && !firstNew && isRun(prev, m),
                               onUpdate: { merge([$0]) }, onReply: { replyTo = $0 }, onEdit: { editing = $0 },
                               onOpenPhoto: { viewing = ViewedImage(url: $0) }, onError: { error = $0 })
            }
            .id(m.id)
        }
        // Mine on the way out, after everything else.
        ForEach(outbox.items(channelId).filter { $0.message == nil }) { p in
            PendingTeamRow(item: p, meId: meId)
        }
    }

    /// To the bottom now and again as the rows and the keyboard settle. No animation: an animated scroll lands short
    /// when a row changes height under it.
    private func settle(_ proxy: ScrollViewProxy, quick: Bool = false) {
        place.settling?.cancel()
        place.pinned = true
        proxy.scrollTo(Self.bottomID, anchor: .bottom)
        place.settling = Task { @MainActor in
            for ms in quick ? [60, 250, 500] : [30, 120, 300, 600, 1000, 1600] {
                try? await Task.sleep(for: .milliseconds(ms))
                if Task.isCancelled { return }
                proxy.scrollTo(Self.bottomID, anchor: .bottom)
            }
        }
    }

    private func sameDay(_ a: String, _ b: String) -> Bool {
        guard let x = Stamp.date(a), let y = Stamp.date(b) else { return true }
        return Calendar.current.isDate(x, inSameDayAs: y)
    }

    /// The next message from the same person within five minutes reads as one run.
    private func isRun(_ prev: TeamMessage?, _ m: TeamMessage) -> Bool {
        guard let p = prev, !p.isDeleted, p.author == m.author, m.replyTo == nil,
              let a = Stamp.date(p.createdAt), let b = Stamp.date(m.createdAt) else { return false }
        return b.timeIntervalSince(a) < 5 * 60
    }

    /// The "New" line sits where I had read to when I opened it.
    private func isFirstNew(_ m: TeamMessage, _ prev: TeamMessage?) -> Bool {
        guard let mark = Stamp.date(readMark), m.author != meId, let at = Stamp.date(m.createdAt), at > mark else { return false }
        guard let p = prev, let pa = Stamp.date(p.createdAt) else { return true }
        return pa <= mark
    }

    // MARK: Loading

    /// The channel as read, plus what I posted that the next read has not
    /// brought yet (paragon_team_post answers with the message itself, so it
    /// takes the pending one's place at once).
    private func shown(_ msgs: [TeamMessage]) -> [TeamMessage] {
        let have = Set(msgs.map(\.id))
        let mine = outbox.items(channelId).compactMap(\.message).filter { !have.contains($0.id) }
        guard !mine.isEmpty else { return msgs }
        let all: [TeamMessage] = msgs + mine
        return all.sorted { (x: TeamMessage, y: TeamMessage) -> Bool in
            let a: Date = Stamp.date(x.createdAt) ?? Date.distantPast
            let b: Date = Stamp.date(y.createdAt) ?? Date.distantPast
            return a < b
        }
    }

    private func merge(_ incoming: [TeamMessage], replaceTail: Bool = false) {
        var map = Dictionary((msgs ?? []).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        if replaceTail, let from = incoming.compactMap({ Stamp.date($0.createdAt) }).min() {
            // The latest page is the truth for everything at or after its first message.
            let ids = Set(incoming.map(\.id))
            for (id, m) in map where (Stamp.date(m.createdAt) ?? .distantPast) >= from && !ids.contains(id) { map[id] = nil }
        }
        for m in incoming { map[m.id] = m }
        // Spelled out: as one chain the compiler gives up on it.
        var dated: [(at: Date, m: TeamMessage)] = []
        for m in map.values { dated.append((at: Stamp.date(m.createdAt) ?? Date.distantPast, m: m)) }
        dated.sort { x, y in
            if x.at != y.at { return x.at < y.at }
            return x.m.id < y.m.id
        }
        let next: [TeamMessage] = dated.map { $0.m }
        // The same as before (most reads): nothing to redraw.
        if next != msgs { msgs = next }
    }

    private func poll() async {
        while !Task.isCancelled {
            do {
                let page = try await API.teamRead(channel: channelId)
                if msgs == nil { more = page.more == true }
                merge(page.messages, replaceTail: true)
                outbox.reconcile(channel: channelId, ids: Set((msgs ?? []).map(\.id)))
                error = nil
            } catch {
                // Not read yet: keep trying under the reason, never an empty channel.
                self.error = error.localizedDescription
            }
            try? await Task.sleep(for: .seconds(4))
        }
    }

    private func older() async {
        guard let first = msgs?.first, !loadingOlder, more else { return }
        loadingOlder = true
        defer { loadingOlder = false }
        do {
            let page = try await API.teamRead(channel: channelId, before: first.createdAt)
            if !page.messages.isEmpty { keepId = first.id }
            merge(page.messages)
            more = page.more == true
        } catch {
            // Left as it was: the button at the top tries again.
            self.error = error.localizedDescription
        }
    }

    private func markRead() {
        guard phase == .active, msgs != nil else { return }
        Task { await model.markRead(channelId) }
    }
}

/// A post of mine still on its way: my face and name, "Sending…" where the
/// time goes, the photos from the phone; rose with "Not sent · Tap to
/// retry" and the reason when it failed, Delete in its menu.
private struct PendingTeamRow: View {
    let item: TeamOutbox.Item
    let meId: String
    @State private var model = TeamModel.shared
    @State private var confirmDelete = false

    var body: some View {
        let failed = item.isFailed
        HStack(alignment: .top, spacing: 8) {
            MemberFace(id: meId, name: model.name(meId), url: model.photo(meId), size: 28)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text(model.name(meId)).font(.fig(14, weight: .bold)).foregroundStyle(Theme.text)
                    Text(failed ? "Not sent · Tap to retry" : "Sending…").font(.fig(11))
                        .foregroundStyle(failed ? Theme.rose : Theme.muted)
                }
                if let r = item.replyTo {
                    HStack(spacing: 5) {
                        Image(systemName: "arrowshape.turn.up.left").font(.system(size: 10))
                        Text(model.first(r.author)).fontWeight(.medium).foregroundStyle(Theme.secondary)
                        Text(r.body.isEmpty ? (r.photos.isEmpty ? "" : "a photo") : r.body).lineLimit(1)
                    }
                    .font(.meta).foregroundStyle(Theme.muted)
                    .padding(.leading, 8)
                    .overlay(alignment: .leading) { Rectangle().fill(Theme.border).frame(width: 2) }
                }
                if !item.body.isEmpty {
                    Text(TeamRichText.render(item.body, meId: meId))
                        .font(.ui).foregroundStyle(failed ? Theme.secondary : Theme.text)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !item.files.isEmpty {
                    let cols = item.files.count == 1 ? [GridItem(.flexible())] : [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)]
                    LazyVGrid(columns: cols, alignment: .leading, spacing: 6) {
                        ForEach(item.files) { f in
                            if let img = f.preview {
                                Color.clear
                                    .aspectRatio(img.size.height > 0 ? img.size.width / img.size.height : 4.0 / 3.0, contentMode: .fit)
                                    .frame(maxHeight: item.files.count == 1 ? 300 : 160)
                                    .overlay { Image(uiImage: img).resizable().scaledToFill() }
                                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            } else if let a = f.existing {
                                TeamPhoto(a: a, maxHeight: item.files.count == 1 ? 300 : 160)
                            }
                        }
                    }
                    .frame(maxWidth: 320, alignment: .leading)
                    .padding(.top, 2)
                }
                if let r = item.reason {
                    Text(r).font(.fig(11)).foregroundStyle(Theme.rose.opacity(0.85)).lineLimit(3)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14).padding(.top, 6).padding(.bottom, 2)
        .background(failed ? Theme.rose.opacity(0.08) : Color.clear)
        .contentShape(Rectangle())
        .onTapGesture { if failed { TeamOutbox.shared.retry(item) } }
        .contextMenu {
            if failed {
                Button { TeamOutbox.shared.retry(item) } label: { Label("Retry", systemImage: "arrow.clockwise") }
            }
            if !item.body.isEmpty {
                Button { UIPasteboard.general.string = item.body } label: { Label("Copy text", systemImage: "doc.on.doc") }
            }
            if failed {
                Button(role: .destructive) { confirmDelete = true } label: { Label("Delete", systemImage: "trash") }
            }
        }
        .confirmationDialog("Delete this message?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { TeamOutbox.shared.delete(item) }
        } message: { Text("It was never posted.") }
    }
}

private struct TeamDayDivider: View {
    let at: String
    var body: some View {
        let d = Stamp.date(at)
        let f = DateFormatter()
        f.dateFormat = d.map { Calendar.current.component(.year, from: $0) == Calendar.current.component(.year, from: Date()) } == true ? "EEEE, MMMM d" : "EEEE, MMMM d, yyyy"
        let label = d.map { Calendar.current.isDateInToday($0) ? "Today" : Calendar.current.isDateInYesterday($0) ? "Yesterday" : f.string(from: $0) } ?? ""
        return HStack(spacing: 10) {
            Rectangle().fill(Theme.border).frame(height: 1)
            Text(label).font(.fig(11, weight: .medium)).foregroundStyle(Theme.secondary)
                .padding(.horizontal, 10).padding(.vertical, 3)
                .overlay(Capsule().strokeBorder(Theme.border))
            Rectangle().fill(Theme.border).frame(height: 1)
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
    }
}

/// Edit what I wrote.
private struct EditMessageSheet: View {
    let message: TeamMessage
    let saved: (TeamMessage) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var saving = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 8) {
                TextField("", text: $text, axis: .vertical)
                    .lineLimit(3...12)
                    .font(.ui).foregroundStyle(Theme.text)
                    .padding(12)
                    .background(RoundedRectangle(cornerRadius: 12).fill(Theme.input))
                    .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.cyan.opacity(0.5)))
                if let error { Text(error).font(.meta).foregroundStyle(Theme.rose) }
                Spacer()
            }
            .padding(16)
            .background(Theme.bg)
            .navigationTitle("Edit message")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }.disabled(saving || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && message.photos.isEmpty)
                }
            }
        }
        .onAppear { text = message.body }
        .presentationDetents([.medium])
    }

    private func save() {
        if text.trimmingCharacters(in: .whitespacesAndNewlines) == message.body.trimmingCharacters(in: .whitespacesAndNewlines) { dismiss(); return }
        saving = true
        Task {
            do { saved(try await API.teamEdit(message: message.id, body: text)); dismiss() }
            catch { self.error = "Not saved: \(error.localizedDescription)" }
            saving = false
        }
    }
}

private struct TeamBottomY: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

private struct TeamTopY: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

private struct TeamContentHeight: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}
