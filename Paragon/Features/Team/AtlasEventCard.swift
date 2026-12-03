import SwiftUI

/// Atlas's posts in team chat (owner, 2026-12-03, design 3, the accent bar), as on the desktop:
/// "Signed & filed" with Open client and Signed copy, and the 6 pm leaderboard with Day / Week.
struct AtlasEventCard: View {
    let e: TeamEvent
    @State private var week = false
    @Environment(\.openURL) private var openURL

    private static let green = Color(hex: 0x10B981)
    private static let violet = Color(hex: 0xA78BFA)
    private static let medals = ["🥇", "🥈", "🥉"]

    static func draws(_ e: TeamEvent) -> Bool { e.type == "signed" || (e.type == "scoreboard" && e.board != nil) }

    var body: some View {
        if e.type == "signed" { signed } else if let b = e.board { scoreboard(week ? b.week : b.day) }
    }

    private func money(_ n: Double) -> String {
        let f = NumberFormatter(); f.numberStyle = .currency; f.currencyCode = "USD"
        f.minimumFractionDigits = n.truncatingRemainder(dividingBy: 1) == 0 ? 0 : 2; f.maximumFractionDigits = 2
        return f.string(from: NSNumber(value: n)) ?? "$\(n)"
    }
    private func talk(_ m: Int) -> String { m >= 60 ? "\(m / 60)h \(m % 60)m" : "\(m)m" }

    private func field(_ k: String, _ v: String, bold: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(k).foregroundStyle(Theme.muted).frame(width: 118, alignment: .leading)
            Text(v).fontWeight(bold ? .semibold : .regular).foregroundStyle(Theme.text).monospacedDigit()
        }.font(.system(size: 14))
    }

    private func bar<C: View>(_ color: Color, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 3) { content() }
            .padding(.leading, 10).padding(.vertical, 2)
            .overlay(alignment: .leading) { Rectangle().fill(color).frame(width: 3) }
            .padding(.top, 2)
    }

    private var signed: some View {
        bar(Self.green) {
            Text("Signed & filed").font(.system(size: 14, weight: .semibold)).foregroundStyle(Self.green)
            field("Customer", [e.customer, e.place].compactMap { $0 }.joined(separator: " · "))
            field("Amount", money(e.amount ?? 0), bold: true)
            field("Company", e.company ?? "—")
            field("Sent by", e.by ?? "—")
            HStack(spacing: 16) {
                if let id = e.leadId, let u = URL(string: "https://solbuild.net/admin/lead/\(id)") {
                    Button { openURL(u) } label: { Label("Open client", systemImage: "arrow.up.right.square") }
                        .foregroundStyle(Self.green)
                }
                if let p = e.pdf, let u = URL(string: p) {
                    Button { openURL(u) } label: { Label("Signed copy", systemImage: "doc.text") }
                        .foregroundStyle(Theme.secondary)
                }
            }
            .font(.system(size: 13, weight: .medium)).padding(.top, 4)
        }
    }

    private func scoreboard(_ b: TeamEvent.Board) -> some View {
        let rows = b.rows.filter { $0.calls + $0.texts > 0 }
        let mostCalls = rows.map(\.calls).max() ?? 0, mostTexts = rows.map(\.texts).max() ?? 0, mostAppts = rows.map(\.appts).max() ?? 0
        return bar(Self.violet) {
            HStack(spacing: 10) {
                Text("\(week ? "Week so far" : "End of day") · \(b.label)").font(.system(size: 14, weight: .semibold)).foregroundStyle(Self.violet)
                ForEach([false, true], id: \.self) { w in
                    Button { week = w } label: {
                        Text(w ? "Week" : "Day").font(.system(size: 12, weight: .medium))
                            .padding(.horizontal, 6).padding(.vertical, 1)
                            .background(week == w ? Self.violet.opacity(0.15) : .clear, in: RoundedRectangle(cornerRadius: 4))
                            .foregroundStyle(week == w ? Self.violet : Theme.muted)
                    }.buttonStyle(.plain)
                }
            }
            field("Sold", "\(money(b.sold)) · \(b.signed) signed", bold: true)
            field("New leads", "\(b.leadsCall + b.leadsWeb) (\(b.leadsCall) called in · \(b.leadsWeb) web forms)")
            field("Appointments set", "\(b.appts)")
            field("Calls · texts", "\(b.calls) calls · \(b.texts) texts")
            if !rows.isEmpty {
                Text("Leaderboard").font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.text).padding(.top, 8)
                ScrollView(.horizontal, showsIndicators: false) {
                    Grid(alignment: .trailing, horizontalSpacing: 14, verticalSpacing: 6) {
                        GridRow {
                            Text("#").gridColumnAlignment(.leading)
                            Text("Person").gridColumnAlignment(.leading)
                            Text("Sold"); Text("Signed"); Text("Appts  ").gridColumnAlignment(.trailing)
                            Text("Calls  "); Text("Talk"); Text("Texts  ")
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
                            }.font(.system(size: 14)).monospacedDigit()
                        }
                    }
                }
            }
            Text("Ranked by sold, then signed, then calls and texts. 📞 most calls · 💬 most texts · 🔥 most appointments")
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
