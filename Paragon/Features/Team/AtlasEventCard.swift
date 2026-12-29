import SwiftUI

/// Atlas's posts in team chat, in the inbox cards' look (owner, 2026-12-28: "act like a theme"; the desktop's
/// `team/posts.css`). Every post is one colored line: Viewed blue, Signed & filed green, Today (8 am) orange into pink,
/// End of day violet with Day / Week / Month. A report's numbers sit on a plain card under its line. Any other event
/// type is not drawn here: the row shows the message body.
struct AtlasEventCard: View {
    let e: TeamEvent
    @State private var tab = 0  // 0 day, 1 week, 2 month
    @Environment(\.openURL) private var openURL
    @Environment(\.horizontalSizeClass) private var sizeClass

    private static let medals = ["🥇", "🥈", "🥉"]

    static func draws(_ e: TeamEvent) -> Bool {
        e.type == "signed" || e.type == "viewed" || (e.type == "scoreboard" && e.board != nil)
            || (e.type == "morning" && e.rows != nil)
    }

    var body: some View {
        switch e.type {
        case "signed": postRow(.signed)
        case "viewed": postRow(.viewed)
        case "morning": morning(e.rows ?? [])
        default: if let b = e.board { scoreboard(tab == 2 ? (b.month ?? b.day) : tab == 1 ? b.week : b.day) }
        }
    }

    // MARK: One line

    private var compact: Bool { sizeClass == .compact }

    /// customer · place · amount (bold) · sent by <by>. Never the company.
    private func details(_ kind: PostKind) -> Text {
        var parts: [Text] = []
        if let c = e.customer, !c.isEmpty { parts.append(Text(c)) }
        if let p = e.place, !p.isEmpty { parts.append(Text(p)) }
        if let a = e.amount, kind == .signed || a > 0 { parts.append(Text(money(a)).fontWeight(.semibold)) }
        if !compact, let b = e.by, !b.isEmpty { parts.append(Text("sent by \(b)")) }
        guard var t = parts.first else { return Text("") }
        for x in parts.dropFirst() { t = t + Text(" · ").foregroundColor(.white.opacity(0.7)) + x }
        return t
    }

    private var leadURL: URL? { e.leadId.flatMap { URL(string: "https://solbuild.net/admin/lead/\($0)") } }

    private func postRow(_ kind: PostKind) -> some View {
        PostLine(kind: kind, details: details(kind), stacked: compact) {
            if let u = leadURL {
                Button { openURL(u) } label: { PostButtonLabel(title: "Open", icon: "arrow.up.right.square") }
                    .buttonStyle(PostButtonStyle())
                    .accessibilityLabel("Open client")
            }
            if kind == .signed, let p = e.pdf, let u = URL(string: p) {
                Button { openURL(u) } label: { PostButtonLabel(title: compact ? nil : "Signed copy", icon: "doc.text") }
                    .buttonStyle(PostButtonStyle())
                    .accessibilityLabel("Signed copy")
            }
        }
        .padding(.top, 3)
        .frame(maxWidth: 640, alignment: .leading)
    }

    /// A report: its line, then its numbers on a plain card.
    private func report<L: View, C: View>(_ line: L, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            line
            VStack(alignment: .leading, spacing: 4) { content() }
                .padding(.horizontal, 12).padding(.top, 9).padding(.bottom, 11)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        .padding(.top, 3)
        .frame(maxWidth: 640, alignment: .leading)
    }

    // MARK: 8 am, today's appointments

    private func morning(_ rows: [TeamEvent.Appt]) -> some View {
        let open = rows.filter { $0.state != "confirmed" }
        let done = rows.filter { $0.state == "confirmed" }
        let total = e.total ?? rows.count
        var head = Text(morningDay) + Text(" · ") + Text("\(total) appointment\(total == 1 ? "" : "s")").fontWeight(.semibold)
        head = head + Text(" · \(done.count) confirmed")
        if !open.isEmpty { head = head + Text(" · ") + Text("\(open.count) not confirmed").fontWeight(.semibold) }
        return report(PostLine(kind: .morning, details: head, stacked: compact) { EmptyView() }) {
            if !open.isEmpty {
                Text("Not confirmed yet (\(open.count))").font(.fig(13, weight: .semibold)).foregroundStyle(Theme.text)
                ForEach(Array(open.enumerated()), id: \.offset) { _, a in apptRow(a) }
            }
            if !done.isEmpty {
                Text("Confirmed (\(done.count))").font(.fig(13, weight: .semibold)).foregroundStyle(Theme.text)
                    .padding(.top, open.isEmpty ? 0 : 6)
                ForEach(Array(done.enumerated()), id: \.offset) { _, a in apptRow(a) }
            }
        }
    }

    private var morningDay: String {
        let p = DateFormatter(); p.locale = Locale(identifier: "en_US_POSIX"); p.dateFormat = "yyyy-MM-dd"
        guard let s = e.date, let d = p.date(from: s) else { return "" }
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US"); f.dateFormat = "EEEE, MMM d"
        return f.string(from: d)
    }

    /// Time, who and where, what and with whom, and whether they said yes. One not confirmed opens the client.
    private func apptRow(_ a: TeamEvent.Appt) -> some View {
        let confirmed = a.state == "confirmed"
        let tint = confirmed ? Color(hex: 0x34D399) : a.state == "never_asked" ? Color(hex: 0xFDA4AF) : Color(hex: 0xFCD34D)
        let word = confirmed ? "Confirmed" : a.state == "never_asked" ? "Never asked" : "No reply"
        let url = confirmed ? nil : a.leadId.flatMap { URL(string: "https://solbuild.net/admin/lead/\($0)") }
        return Button { if let url { openURL(url) } } label: {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(a.time ?? "").monospacedDigit().foregroundStyle(Theme.text).frame(width: 60, alignment: .trailing)
                VStack(alignment: .leading, spacing: 1) {
                    (Text(a.customer ?? "—").fontWeight(.semibold).foregroundColor(Theme.text)
                     + Text((a.place).map { "  \($0)" } ?? "").foregroundColor(Theme.muted))
                    Text([a.type, a.who].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.fig(12)).foregroundStyle(Theme.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .multilineTextAlignment(.leading)
                Text(word).font(.fig(12, weight: .semibold)).foregroundStyle(tint)
                    .padding(.horizontal, 8).padding(.vertical, 2)
                    .background(tint.opacity(0.14), in: Capsule())
                    .fixedSize()
            }
            .font(.fig(13))
            .padding(.vertical, 5)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .allowsHitTesting(url != nil)
        .accessibilityElement(children: .combine)
        .accessibilityHint(url == nil ? "" : "Opens the client")
    }

    private func money(_ n: Double) -> String {
        let f = NumberFormatter(); f.numberStyle = .currency; f.currencyCode = "USD"
        f.minimumFractionDigits = n.truncatingRemainder(dividingBy: 1) == 0 ? 0 : 2; f.maximumFractionDigits = 2
        return f.string(from: NSNumber(value: n)) ?? "$\(n)"
    }
    private func talk(_ m: Int) -> String { m >= 60 ? "\(m / 60)h \(m % 60)m" : "\(m)m" }

    private func field(_ k: String, _ v: Text) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(k).foregroundStyle(Theme.muted).frame(width: 132, alignment: .leading)
            v.foregroundColor(Theme.text).monospacedDigit()
        }.font(.ui)
    }

    private func footnote(_ b: TeamEvent.Board) -> String {
        guard b.prev != nil, let vs = b.vs else { return "" }
        return " · ▲▼ against \(vs) up to the same point"
    }

    /// "$2,490 a day · 31% of the $8,000 goal ▲$120 vs yesterday ▼$300 vs last week".
    private func velocityText(_ v: TeamEvent.Velocity) -> Text {
        let per = v.perDay.rounded()
        var t = Text(money(per)).fontWeight(.semibold) + Text(" a day")
        if let g = v.goal, g > 0, let pct = v.pct {
            t = t + Text(" · ") + Text("\(Int(pct))%").fontWeight(.semibold) + Text(" of the \(money(g)) goal")
        }
        if let d = v.prevDay {
            t = t + delta(per, d.rounded(), money: true) + Text(" vs yesterday").font(.fig(12)).foregroundColor(Theme.muted)
        }
        if let w = v.prevWeek {
            t = t + delta(per, w.rounded(), money: true) + Text(" vs last week").font(.fig(12)).foregroundColor(Theme.muted)
        }
        return t
    }

    /// The tabs this post has: Day and Week always, Month on posts since 2026-12-05.
    private var tabs: [Int] { e.board?.month == nil ? [0, 1] : [0, 1, 2] }

    private func delta(_ now: Int, _ then: Int?, lead: Bool = true) -> Text {
        delta(Double(now), then.map { Double($0) }, lead: lead)
    }

    /// The change against the previous period: ▲ green, ▼ rose, = when the same; nothing on an older post.
    private func delta(_ now: Double, _ then: Double?, money m: Bool = false, lead: Bool = true) -> Text {
        guard let then else { return Text("") }
        let d = ((now - then) * 100).rounded() / 100
        let v = m ? money(abs(d)) : "\(Int(abs(d)))"
        let s = d > 0 ? "▲\(v)" : d < 0 ? "▼\(v)" : "="
        let c = d > 0 ? Color(hex: 0x10B981) : d < 0 ? Theme.rose : Theme.muted
        return Text((lead ? " " : "") + s).font(.fig(12)).foregroundColor(c)
    }

    private func scoreboard(_ b: TeamEvent.Board) -> some View {
        // Everyone with a number: a sale, a signing, an appointment, a call, talk time or a text (owner, 2026-12-11).
        let rows = b.rows.filter { $0.sold > 0 || $0.signed > 0 || $0.appts > 0 || $0.calls > 0 || $0.talkMin > 0 || $0.texts > 0 }
        let mostCalls = rows.map(\.calls).max() ?? 0, mostTexts = rows.map(\.texts).max() ?? 0, mostAppts = rows.map(\.appts).max() ?? 0
        let line = PostLine(kind: .evening, title: ["End of day", "Week so far", "Month so far"][tab],
                            details: Text(b.label), stacked: compact) {
            HStack(spacing: 2) {
                ForEach(tabs, id: \.self) { t in
                    Button { tab = t } label: {
                        Text(["Day", "Week", "Month"][t]).font(.fig(12, weight: .semibold))
                            .padding(.horizontal, 9).frame(height: 26)
                            .background(tab == t ? Color.white : .clear, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                            .foregroundStyle(tab == t ? Color(hex: 0x2A1A66) : Color.white)
                            .contentShape(Rectangle().inset(by: -6))
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(tab == t ? .isSelected : [])
                }
            }
            .padding(2)
            .background(Color.black.opacity(0.26), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .fixedSize()
        }
        return report(line) {
            let p = b.prev
            let soldText: Text = Text(money(b.sold)).fontWeight(.semibold) + delta(b.sold, p?.sold, money: true)
            let signedText: Text = Text(" · \(b.signed) signed") + delta(b.signed, p?.signed)
            field("Sold", soldText + signedText)
            if let v = e.velocity { field("Sale velocity", velocityText(v)) }
            let leads = b.leadsCall + b.leadsWeb
            let prevLeads: Int? = p.map { ($0.leadsCall ?? 0) + ($0.leadsWeb ?? 0) }
            let leadsText: Text = Text("\(leads)") + delta(leads, prevLeads)
            field("New leads", leadsText + Text(" (\(b.leadsCall) called in · \(b.leadsWeb) web forms)").foregroundColor(Theme.muted))
            field("Appointments set", Text("\(b.appts)") + delta(b.appts, p?.appts))
            let callsText: Text = Text("\(b.calls) calls") + delta(b.calls, p?.calls)
            let textsText: Text = Text(" · \(b.texts) texts") + delta(b.texts, p?.texts)
            field("Calls · texts", callsText + textsText)
            if let p, let vs = b.vs {
                field(vs.prefix(1).uppercased() + String(vs.dropFirst()),
                      Text("\(p.label ?? ""): \(money(p.sold)) · \(p.signed) signed · \(p.appts) appts · \(p.calls) calls · \(p.texts) texts").foregroundColor(Theme.muted))
            }
            if !rows.isEmpty {
                Text("Leaderboard").font(.fig(15, weight: .semibold)).foregroundStyle(Theme.text).padding(.top, 8)
                ScrollView(.horizontal, showsIndicators: false) {
                    Grid(alignment: .trailing, horizontalSpacing: 14, verticalSpacing: 6) {
                        GridRow {
                            Text("#").gridColumnAlignment(.leading)
                            Text("Person").gridColumnAlignment(.leading)
                            Text("Sold"); Text("Signed"); Text("Appts  ").gridColumnAlignment(.trailing)
                            Text("Calls  "); Text("Talk"); Text("Texts  ")
                            if b.prev != nil { Text("vs \(b.vs == "yesterday" ? "yday" : b.vs ?? "")") }
                        }.font(.fig(12)).foregroundStyle(Theme.muted)
                        ForEach(Array(rows.enumerated()), id: \.offset) { i, r in
                            GridRow {
                                Text(i < 3 ? Self.medals[i] : "\(i + 1)").foregroundStyle(Theme.muted)
                                Text(r.name).fontWeight(i == 0 ? .semibold : .regular).foregroundStyle(Theme.text).lineLimit(1)
                                Text(r.sold > 0 ? money(r.sold) : "—").foregroundStyle(r.sold > 0 ? Theme.text : Theme.muted)
                                Text(r.signed > 0 ? "\(r.signed)" : "—").foregroundStyle(r.signed > 0 ? Theme.text : Theme.muted)
                                badge(r.appts > 0 ? "\(r.appts)" : "—", r.appts > 0 && r.appts == mostAppts ? "🔥" : nil)
                                badge("\(r.calls)", r.calls > 0 && r.calls == mostCalls ? "📞" : nil)
                                Text(talk(r.talkMin)).foregroundStyle(Theme.secondary)
                                badge("\(r.texts)", r.texts > 0 && r.texts == mostTexts ? "💬" : nil)
                                if b.prev != nil { delta(r.calls + r.texts, (r.prev?.calls ?? 0) + (r.prev?.texts ?? 0), lead: false) }
                            }.font(.ui).monospacedDigit()
                        }
                    }
                }
            }
            Text("Ranked by sold, then signed, then calls and texts. 📞 most calls · 💬 most texts · 🔥 most appointments\(footnote(b))")
                .font(.fig(11)).foregroundStyle(Theme.muted).padding(.top, 2)
        }
    }

    /// The number, then a fixed slot for its badge, so the numbers stay in one column.
    private func badge(_ n: String, _ e: String?) -> some View {
        HStack(spacing: 2) {
            Text(n).foregroundStyle(Theme.text)
            Text(e ?? "").font(.fig(12)).frame(width: 18, alignment: .leading)
        }
    }
}

/// The colors, icon and name of each post Atlas makes.
enum PostKind {
    case signed, viewed, morning, evening

    var title: String {
        switch self {
        case .signed: return "Signed & filed"
        case .viewed: return "Viewed"
        case .morning: return "Today"
        case .evening: return "End of day"
        }
    }
    var icon: String {
        switch self {
        case .signed: return "checkmark"
        case .viewed: return "eye"
        case .morning: return "sunrise"
        case .evening: return "trophy"
        }
    }
    /// The light at the left and in the far corner, then the color it falls off into.
    fileprivate var light: (Color, Color) {
        switch self {
        case .signed: return (Color(hex: 0x00B85C), Color(hex: 0x00D9A0))
        case .viewed: return (Color(hex: 0x1F7BFF), Color(hex: 0x00CFFF))
        case .morning: return (Color(hex: 0xFF7A1A), Color(hex: 0xFF3D7F))
        case .evening: return (Color(hex: 0x5546FF), Color(hex: 0xB23DFF))
        }
    }
    /// The dark base across the line, left to right.
    fileprivate var base: [Color] {
        switch self {
        case .signed: return [Color(hex: 0x0D4A32), Color(hex: 0x0B6A57)]
        case .viewed: return [Color(hex: 0x18366A), Color(hex: 0x0B6580)]
        case .morning: return [Color(hex: 0x64351C), Color(hex: 0x7B2548)]
        case .evening: return [Color(hex: 0x2A246A), Color(hex: 0x5A2580)]
        }
    }
}

/// One post's line: its icon and name, the details, then its buttons. On a phone the details go under the name and wrap,
/// whole (owner, 2026-12-28: "cuts off texts").
struct PostLine<Actions: View>: View {
    let kind: PostKind
    var title: String?
    let details: Text
    var stacked = false
    @ViewBuilder let actions: () -> Actions

    var body: some View {
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 1)) : AnyLayout(HStackLayout(spacing: 10))
        HStack(spacing: 6) {
            layout {
                HStack(spacing: 6) {
                    Image(systemName: kind.icon).font(.system(size: 12, weight: .bold))
                    Text(title ?? kind.title).font(.fig(13, weight: .bold))
                }
                .fixedSize()
                details
                    .font(.fig(13))
                    .lineLimit(stacked ? nil : 1).truncationMode(.tail)
                    .fixedSize(horizontal: false, vertical: true)
                    .monospacedDigit()
            }
            .shadow(color: .black.opacity(0.35), radius: 1.5, y: 1)
            .accessibilityElement(children: .combine)
            Spacer(minLength: 4)
            actions()
        }
        .foregroundStyle(.white)
        .padding(.leading, 12).padding(.trailing, 6).padding(.vertical, 6)
        .frame(minHeight: 40)
        .background { fill }
        .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
    }

    private var fill: some View {
        ZStack {
            LinearGradient(colors: kind.base, startPoint: .leading, endPoint: .trailing)
            RadialGradient(colors: [kind.light.0, kind.light.1.opacity(0.62), .clear],
                           center: UnitPoint(x: 0.82, y: 1), startRadius: 0, endRadius: 150)
            RadialGradient(colors: [kind.light.0.opacity(0.85), kind.light.0.opacity(0.4), .clear],
                           center: UnitPoint(x: 0.03, y: 0), startRadius: 0, endRadius: 115)
        }
        .accessibilityHidden(true)
    }
}

/// A button on a post's line: the icon, then the words (none for icon only).
struct PostButtonLabel: View {
    let title: String?
    let icon: String

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: icon).font(.system(size: 14))
            if let title { Text(title).font(.fig(12, weight: .semibold)).lineLimit(1) }
        }
        .fixedSize()
    }
}

/// Dark glass on the color, 30 tall with a bigger touch area; pressed goes darker.
struct PostButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(.white)
            .padding(.horizontal, 9)
            .frame(minWidth: 32, minHeight: 30)
            .background(Color.black.opacity(configuration.isPressed ? 0.44 : 0.26), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .contentShape(Rectangle().inset(by: -6))
    }
}

/// What Atlas posts in a channel (the desktop's gear beside the bell): only an owner (Mason, Ryan) sees it.
struct AtlasPostsSheet: View {
    let channelId: String
    let channelName: String
    @Binding var posts: TeamAtlasPosts?
    @Environment(\.dismiss) private var dismiss
    @State private var error: String?

    private static let items: [(key: String, label: String, sub: String)] = [
        ("signed", "Signed & filed", "A customer signs and the signed copy is filed on their record."),
        ("viewed", "Viewed", "A customer opens their proposal for the first time."),
        ("scoreboard", "End of day leaderboard", "5 pm: sold, signed, new leads, appointments, calls and texts, and everyone’s numbers for the day, week and month, against yesterday, last week and last month."),
    ]

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach(Self.items, id: \.key) { it in
                        Toggle(isOn: Binding(get: { posts?.posts[it.key] == true }, set: { set(it.key, $0) })) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(it.label).font(.ui).foregroundStyle(Theme.text)
                                Text(it.sub).font(.meta).foregroundStyle(Theme.muted)
                            }
                        }
                        .tint(Theme.cyan)
                    }
                } footer: {
                    Text("Only Mason and Ryan can change these.")
                }
                .listRowBackground(Theme.card)
                if let error { Text(error).font(.meta).foregroundStyle(Theme.rose).listRowBackground(Theme.bg) }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.bg)
            .navigationTitle("What Atlas posts in # \(channelName)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }

    private func set(_ key: String, _ on: Bool) {
        guard let p = posts else { return }
        var next = p.posts; next[key] = on
        posts = TeamAtlasPosts(canEdit: p.canEdit, atlasIn: on ? true : p.atlasIn, posts: next)
        error = nil
        Task {
            do { posts = try await API.teamAtlasPosts(channel: channelId, set: key, on: on) }
            catch {
                self.error = "Not saved: \(error.localizedDescription)"
                if let fresh = try? await API.teamAtlasPosts(channel: channelId) { posts = fresh }
            }
        }
    }
}
