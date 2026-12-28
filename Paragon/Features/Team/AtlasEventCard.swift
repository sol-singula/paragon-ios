import SwiftUI

/// Atlas's posts in team chat, as on the desktop. "Signed & filed" and "Viewed" are design D (owner, 2026-12-04): one
/// line in a tinted swallowtail flag (label with its icon, then the details, truncating), with outlined buttons after
/// it, and the tint drifting slowly ("Drift"; still for Reduce Motion). The 5 pm leaderboard keeps its accent bar with
/// Day / Week / Month, each against yesterday / last week / last month up to the same point (owner, 2026-12-05). Any
/// other event type is not drawn here: the row shows the message body.
struct AtlasEventCard: View {
    let e: TeamEvent
    @State private var tab = 0  // 0 day, 1 week, 2 month
    @Environment(\.openURL) private var openURL
    @Environment(\.horizontalSizeClass) private var sizeClass

    private static let violet = Color(hex: 0xA78BFA)
    private static let medals = ["🥇", "🥈", "🥉"]

    static func draws(_ e: TeamEvent) -> Bool {
        e.type == "signed" || e.type == "viewed" || (e.type == "scoreboard" && e.board != nil)
    }

    var body: some View {
        switch e.type {
        case "signed": flagRow(.signed)
        case "viewed": flagRow(.viewed)
        default: if let b = e.board { scoreboard(tab == 2 ? (b.month ?? b.day) : tab == 1 ? b.week : b.day) }
        }
    }

    // MARK: Design D, the flag

    private var compact: Bool { sizeClass == .compact }

    /// customer · place · amount (bold) · sent by <by>. Never the company.
    private func details(_ kind: AtlasFlag.Kind) -> Text {
        var parts: [Text] = []
        if let c = e.customer, !c.isEmpty { parts.append(Text(c)) }
        if let p = e.place, !p.isEmpty { parts.append(Text(p)) }
        if let a = e.amount, kind == .signed || a > 0 { parts.append(Text(money(a)).fontWeight(.semibold)) }
        if !compact, let b = e.by, !b.isEmpty { parts.append(Text("sent by \(b)")) }
        guard var t = parts.first else { return Text("") }
        for x in parts.dropFirst() { t = t + Text(" · ").foregroundColor(Theme.muted) + x }
        return t
    }

    private var leadURL: URL? { e.leadId.flatMap { URL(string: "https://solbuild.net/admin/lead/\($0)") } }

    private func flagRow(_ kind: AtlasFlag.Kind) -> some View {
        HStack(spacing: 8) {
            AtlasFlag(kind: kind, details: details(kind), stacked: compact)
            if let u = leadURL {
                Button { openURL(u) } label: { OutlinedLabel(title: "Open", icon: "arrow.up.right.square") }
                    .buttonStyle(OutlinedButtonStyle())
                    .accessibilityLabel("Open client")
            }
            if kind == .signed, let p = e.pdf, let u = URL(string: p) {
                Button { openURL(u) } label: { OutlinedLabel(title: compact ? nil : "Signed copy", icon: "doc.text") }
                    .buttonStyle(OutlinedButtonStyle())
                    .accessibilityLabel("Signed copy")
            }
        }
        .padding(.top, 3)
        .frame(maxWidth: 640, alignment: .leading)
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
        return Text((lead ? " " : "") + s).font(.system(size: 12)).foregroundColor(c)
    }

    private func bar<C: View>(_ color: Color, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 3) { content() }
            .padding(.leading, 10).padding(.vertical, 2)
            .overlay(alignment: .leading) { Rectangle().fill(color).frame(width: 3) }
            .padding(.top, 2)
    }

    private func scoreboard(_ b: TeamEvent.Board) -> some View {
        // Everyone with a number: a sale, a signing, an appointment, a call, talk time or a text (owner, 2026-12-11).
        let rows = b.rows.filter { $0.sold > 0 || $0.signed > 0 || $0.appts > 0 || $0.calls > 0 || $0.talkMin > 0 || $0.texts > 0 }
        let mostCalls = rows.map(\.calls).max() ?? 0, mostTexts = rows.map(\.texts).max() ?? 0, mostAppts = rows.map(\.appts).max() ?? 0
        return bar(Self.violet) {
            HStack(spacing: 10) {
                Text("\(["End of day", "Week so far", "Month so far"][tab]) · \(b.label)").font(.ui.weight(.semibold)).foregroundStyle(Self.violet)
                ForEach(tabs, id: \.self) { t in
                    Button { tab = t } label: {
                        Text(["Day", "Week", "Month"][t]).font(.system(size: 12, weight: .medium))
                            .padding(.horizontal, 6).padding(.vertical, 1)
                            .background(tab == t ? Self.violet.opacity(0.15) : .clear, in: RoundedRectangle(cornerRadius: 4))
                            .foregroundStyle(tab == t ? Self.violet : Theme.muted)
                    }.buttonStyle(.plain)
                }
            }
            let p = b.prev
            let soldText: Text = Text(money(b.sold)).fontWeight(.semibold) + delta(b.sold, p?.sold, money: true)
            let signedText: Text = Text(" · \(b.signed) signed") + delta(b.signed, p?.signed)
            field("Sold", soldText + signedText)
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
                Text("Leaderboard").font(.ui.weight(.semibold)).foregroundStyle(Theme.text).padding(.top, 8)
                ScrollView(.horizontal, showsIndicators: false) {
                    Grid(alignment: .trailing, horizontalSpacing: 14, verticalSpacing: 6) {
                        GridRow {
                            Text("#").gridColumnAlignment(.leading)
                            Text("Person").gridColumnAlignment(.leading)
                            Text("Sold"); Text("Signed"); Text("Appts  ").gridColumnAlignment(.trailing)
                            Text("Calls  "); Text("Talk"); Text("Texts  ")
                            if b.prev != nil { Text("vs \(b.vs == "yesterday" ? "yday" : b.vs ?? "")") }
                        }.font(.system(size: 12)).foregroundStyle(Theme.muted)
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
                .font(.system(size: 11)).foregroundStyle(Theme.muted).padding(.top, 2)
        }
    }

    /// The number, then a fixed slot for its badge, so the numbers stay in one column.
    private func badge(_ n: String, _ e: String?) -> some View {
        HStack(spacing: 2) {
            Text(n).foregroundStyle(Theme.text)
            Text(e ?? "").font(.system(size: 12)).frame(width: 18, alignment: .leading)
        }
    }
}

/// The tinted swallowtail flag: label and icon, then the details on the same line, truncating. On a phone the details
/// go under the label and wrap, whole (owner, 2026-12-28: "cuts off texts").
struct AtlasFlag: View {
    enum Kind {
        case signed, viewed
        var fill: Color { self == .signed ? Color(red: 16 / 255, green: 185 / 255, blue: 129 / 255) : Color(red: 59 / 255, green: 130 / 255, blue: 246 / 255) }
        var label: Color { self == .signed ? Color(red: 52 / 255, green: 211 / 255, blue: 153 / 255) : Color(red: 147 / 255, green: 197 / 255, blue: 253 / 255) }
        /// The neighbouring hue the tint drifts through: teal for green, indigo for blue.
        var neighbour: Color { self == .signed ? Color(red: 45 / 255, green: 212 / 255, blue: 191 / 255) : Color(red: 99 / 255, green: 102 / 255, blue: 241 / 255) }
        var icon: String { self == .signed ? "checkmark" : "eye" }
        var title: String { self == .signed ? "Signed & filed" : "Viewed" }
    }

    let kind: Kind
    let details: Text
    var stacked = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var drift = false

    var body: some View {
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2)) : AnyLayout(HStackLayout(spacing: 8))
        layout {
            HStack(spacing: 4) {
                Image(systemName: kind.icon).font(.system(size: 12, weight: .bold))
                Text(kind.title).font(.system(size: 13, weight: .semibold))
            }
            .foregroundStyle(kind.label)
            .fixedSize()
            details
                .font(.system(size: 13)).foregroundColor(Theme.text)
                .lineLimit(stacked ? nil : 1).truncationMode(.tail)
                .fixedSize(horizontal: false, vertical: true)
                .monospacedDigit()
        }
        .padding(.top, 7).padding(.bottom, 7).padding(.leading, 12).padding(.trailing, 30)
        .background { tint }
        .clipShape(SwallowtailFlag())
        .accessibilityElement(children: .combine)
    }

    /// "Drift": the fill at .18 / .34, the neighbouring hue at .24, then .18 / .34 again, three times the flag's width,
    /// sliding back and forth over 10 s. Still for Reduce Motion.
    private var tint: some View {
        GeometryReader { g in
            let w = max(g.size.width, 1)
            LinearGradient(stops: [
                .init(color: kind.fill.opacity(0.18), location: 0),
                .init(color: kind.fill.opacity(0.34), location: 0.25),
                .init(color: kind.neighbour.opacity(0.24), location: 0.5),
                .init(color: kind.fill.opacity(0.18), location: 0.75),
                .init(color: kind.fill.opacity(0.34), location: 1),
            ], startPoint: .leading, endPoint: .trailing)
            .frame(width: w * 3, height: g.size.height)
            .offset(x: drift && !reduceMotion ? -w * 2 : 0)
        }
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 10).repeatForever(autoreverses: true)) { drift = true }
        }
        .onChange(of: reduceMotion) { _, r in
            if r { drift = false } else { withAnimation(.easeInOut(duration: 10).repeatForever(autoreverses: true)) { drift = true } }
        }
    }
}

/// A rectangle with its left corners rounded (6) and the right end cut into a swallowtail notch (14 deep, at mid-height).
struct SwallowtailFlag: Shape {
    var radius: CGFloat = 6
    var notch: CGFloat = 14

    func path(in r: CGRect) -> Path {
        let rad = min(radius, r.height / 2, r.width / 2)
        let cut = min(notch, max(r.width - rad, 0))
        var p = Path()
        p.move(to: CGPoint(x: r.minX + rad, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX - cut, y: r.midY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
        p.addLine(to: CGPoint(x: r.minX + rad, y: r.maxY))
        p.addArc(tangent1End: CGPoint(x: r.minX, y: r.maxY), tangent2End: CGPoint(x: r.minX, y: r.maxY - rad), radius: rad)
        p.addLine(to: CGPoint(x: r.minX, y: r.minY + rad))
        p.addArc(tangent1End: CGPoint(x: r.minX, y: r.minY), tangent2End: CGPoint(x: r.minX + rad, y: r.minY), radius: rad)
        p.closeSubpath()
        return p
    }
}

/// An outlined button's face: the icon, then the words (none for icon only).
struct OutlinedLabel: View {
    let title: String?
    let icon: String

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: icon).font(.system(size: 14))
            if let title { Text(title).font(.system(size: 12, weight: .semibold)).lineLimit(1) }
        }
        .fixedSize()
    }
}

/// Clearly a button: a rounded outline (8), no fill, 34 tall at least; pressed fills a little and sinks 1 pt.
struct OutlinedButtonStyle: ButtonStyle {
    @Environment(\.colorScheme) private var scheme

    func makeBody(configuration: Configuration) -> some View {
        let dark = scheme == .dark
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        return configuration.label
            .foregroundStyle(Theme.text)
            .padding(.horizontal, 10)
            .frame(minWidth: 34, minHeight: 34)
            .background(shape.fill(configuration.isPressed ? (dark ? Color.white.opacity(0.08) : Color.black.opacity(0.06)) : Color.clear))
            .overlay(shape.strokeBorder(dark ? Color.white.opacity(0.24) : Color.black.opacity(0.20), lineWidth: 1))
            .contentShape(shape.inset(by: -4))
            .offset(y: configuration.isPressed ? 1 : 0)
            .animation(.easeOut(duration: 0.08), value: configuration.isPressed)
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
