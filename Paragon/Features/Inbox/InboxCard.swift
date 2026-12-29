import SwiftUI

/// The inbox's cards (owner, 2026-12-28), the desktop's `inbox/rows.css`: one look per kind of row, the same on the row
/// and on the block at the top of its conversation. Only a new lead glows outside its card.
enum CardKind {
    case call, new, retry, promise, follow, missed, text

    var symbol: String? {
        switch self {
        case .call: return "phone.connection.fill"
        case .new, .retry: return "phone.fill"
        case .promise: return "hand.raised.fill"
        case .follow: return "arrow.turn.down.right"
        case .missed: return "phone.fill.arrow.down.left"
        case .text: return nil
        }
    }

    /// The dark base across the card, left to right.
    fileprivate var base: [Color] {
        switch self {
        case .call: return [Color(hex: 0x008A35), Color(hex: 0x00A540)]
        case .new: return [Color(hex: 0x8A4300), Color(hex: 0x8F3200)]
        case .retry: return [Color(hex: 0x5E4300), Color(hex: 0x6E4C00)]
        case .promise: return [Color(hex: 0x381F61), Color(hex: 0x71257F)]
        case .follow: return [Color(hex: 0x173261), Color(hex: 0x0B6580)]
        case .missed: return [Color(hex: 0x5B172D), Color(hex: 0x7C1F5A)]
        case .text: return [Theme.card, Theme.card]
        }
    }

    /// The light behind the face.
    fileprivate var glow: Color {
        switch self {
        case .call: return Color(hex: 0x2BFF7A)
        case .new: return Color(hex: 0xFFD21A)
        case .retry: return Color(hex: 0xFFB800, opacity: 0.78)
        case .promise: return Color(hex: 0x8B3DFF)
        case .follow: return Color(hex: 0x1F7BFF)
        case .missed: return Color(hex: 0xFF2352)
        case .text: return .clear  // no tint on a plain conversation (owner, 2026-12-28)
        }
    }

    /// The light in the far corner, behind the big icon: its center, then its edge.
    fileprivate var corner: (Color, Color) {
        switch self {
        case .call: return (Color(hex: 0x3DFF7F), Color(hex: 0x00E851))
        case .new: return (Color(hex: 0xFFCB0A), Color(hex: 0xFF8F00))
        case .retry: return (Color(hex: 0xFFB000, opacity: 0.66), Color(hex: 0xFFB000, opacity: 0.33))
        case .promise: return (Color(hex: 0x8B3DFF), Color(hex: 0xE83DFF, opacity: 0.62))
        case .follow: return (Color(hex: 0x1F7BFF), Color(hex: 0x00CFFF, opacity: 0.62))
        case .missed: return (Color(hex: 0xFF2352), Color(hex: 0xFF2FA8, opacity: 0.62))
        case .text: return (.clear, .clear)
        }
    }

    fileprivate var icon: Color {
        switch self {
        case .call: return Color(hex: 0xEBFFF2, opacity: 0.5)
        case .new: return Color(hex: 0xFFF6CF, opacity: 0.62)
        case .retry: return Color(hex: 0xFFD968, opacity: 0.4)
        case .promise: return Color(hex: 0xDCC4FF, opacity: 0.5)
        case .follow: return Color(hex: 0xB0D6FF, opacity: 0.5)
        case .missed: return Color(hex: 0xFFB3C3, opacity: 0.5)
        case .text: return .clear
        }
    }
}

/// The card's color, light and big soft icon.
struct CardFill: View {
    let kind: CardKind
    var radius: CGFloat = 16
    var iconSize: CGFloat = 58
    /// How far the lights reach: a row is small, the block over a conversation is not.
    var reach: CGFloat = 1

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        ZStack {
            LinearGradient(colors: kind.base, startPoint: .leading, endPoint: .trailing)
            RadialGradient(colors: [kind.corner.0, kind.corner.1, .clear],
                           center: UnitPoint(x: 0.9, y: 0.92), startRadius: 0, endRadius: 150 * reach)
            RadialGradient(colors: [kind.glow, kind.glow.opacity(0.45), .clear],
                           center: UnitPoint(x: 0.03, y: 0.08), startRadius: 0, endRadius: 115 * reach)
        }
        .overlay(alignment: .bottomTrailing) {
            if let s = kind.symbol {
                Image(systemName: s)
                    .font(.system(size: iconSize, weight: .light))
                    .foregroundStyle(kind.icon)
                    .rotationEffect(.degrees(-12))
                    .offset(x: -4, y: iconSize * 0.3)
            }
        }
        .clipShape(shape)
        .shadow(color: kind == .new ? Color(hex: 0xFF9600, opacity: 0.7) : .clear, radius: 11)
        .accessibilityHidden(true)
    }
}

/// Which new leads are arriving now: a card plays its comet once, the first time it is seen, and not for what was
/// already there when the inbox opened (unless its form is under two minutes old).
@MainActor
enum Arrivals {
    static let length: TimeInterval = 2.1
    private static var since: Date?
    private static var seen: [String: Date] = [:]

    /// When this card's comet started, or nil for none.
    static func start(_ id: String, submittedAt: String?) -> Date? {
        let now = Date()
        let opened = since ?? now
        since = opened
        if seen[id] == nil {
            let young = Stamp.date(submittedAt).map { now.timeIntervalSince($0) < 120 } ?? false
            seen[id] = young || now.timeIntervalSince(opened) > 5 ? now : .distantPast
        }
        guard let s = seen[id], now.timeIntervalSince(s) < length else { return nil }
        return s
    }

    /// The inbox is on screen: what comes from here on is new.
    static func opened() { if since == nil { since = Date() } }
}

/// A streak of light that laps the card's border twice and fades while it is still moving forward (owner, 2026-12-28:
/// the first one "suddenly turned backwards" at the end). Head and tail only ever grow.
struct CometBorder: View {
    let id: String
    let submittedAt: String?
    var radius: CGFloat = 16

    @Environment(\.accessibilityReduceMotion) private var still
    @State private var start: Date?

    var body: some View {
        ZStack {
            if let s = start, !still {
                TimelineView(.animation) { ctx in
                    streak(min(1, max(0, ctx.date.timeIntervalSince(s) / Arrivals.length)))
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onAppear { if start == nil { start = Arrivals.start(id, submittedAt: submittedAt) } }
        .task(id: start) {
            guard start != nil else { return }
            try? await Task.sleep(nanoseconds: UInt64((Arrivals.length + 0.1) * 1_000_000_000))
            start = nil
        }
    }

    private func streak(_ t: Double) -> some View {
        // Laps from the top left; the tail's place, then how long the streak is.
        let tail: Double = t < 0.25 ? 0.34 * t / 0.25 : 0.34 + 1.98 * (t - 0.25) / 0.75
        let long: Double = t < 0.25 ? 0.01 + 0.25 * t / 0.25 : 0.26
        let fade: Double = t < 0.76 ? 1 : max(0, 1 - (t - 0.76) / 0.24)
        let a = tail.truncatingRemainder(dividingBy: 1)
        let b = a + long
        let style = StrokeStyle(lineWidth: 4, lineCap: .round)
        let shape = RoundedRectangle(cornerRadius: radius - 1.5, style: .continuous).inset(by: 1.5)
        return ZStack {
            shape.trim(from: a, to: min(1, b)).stroke(Color(hex: 0xFFFBE6), style: style)
            if b > 1 { shape.trim(from: 0, to: b - 1).stroke(Color(hex: 0xFFFBE6), style: style) }
        }
        .shadow(color: Color(hex: 0xFFF1B8), radius: 3)
        .shadow(color: Color(hex: 0xFFB300), radius: 8)
        .opacity(fade)
    }
}

/// Four bars moving: someone is talking.
struct TalkBars: View {
    @Environment(\.accessibilityReduceMotion) private var still
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 20, paused: still)) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            HStack(spacing: 2) {
                ForEach(0..<4, id: \.self) { i in
                    let wave: Double = still ? 0.7 : 0.35 + 0.65 * abs(sin(t * 3.4 + Double(i) * 1.7))
                    Capsule().frame(width: 2.5, height: 13 * wave)
                }
            }
            .frame(height: 13)
        }
        .accessibilityHidden(true)
    }
}
