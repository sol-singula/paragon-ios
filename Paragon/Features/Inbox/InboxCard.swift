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

/// A streak of light that circles a new lead's border for its first five minutes, or until one of us texts or calls
/// (owner, 2026-12-28: "a lot of people somehow don't realize when a new lead comes in"). `since` is when the card came
/// up, so it is the same five minutes on every screen. One way, one speed, and it fades while still moving. With Reduce
/// Motion it is a steady bright ring.
struct CometBorder: View {
    let since: Date?
    let touched: Bool
    var radius: CGFloat = 16

    static let length: TimeInterval = 5 * 60
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var on = false
    @State private var born = Date()

    var body: some View {
        ZStack {
            if on {
                Group {
                    if still {
                        RoundedRectangle(cornerRadius: radius - 1.5, style: .continuous).inset(by: 1.5)
                            .stroke(Color(hex: 0xFFFBE6), lineWidth: 2.5)
                            .shadow(color: Color(hex: 0xFFB300), radius: 8)
                    } else {
                        TimelineView(.animation) { ctx in streak(max(0, ctx.date.timeIntervalSince(born))) }
                    }
                }
                .transition(.opacity)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .task(id: touched) {
            let left = since.map { Self.length - Date().timeIntervalSince($0) } ?? 0
            if touched || left <= 0 {
                withAnimation(.linear(duration: 0.6)) { on = false }
                return
            }
            if !on { born = Date(); on = true }
            try? await Task.sleep(for: .seconds(left))
            guard !Task.isCancelled else { return }
            withAnimation(.linear(duration: 0.6)) { on = false }
        }
    }

    /// It grows out of the corner for half a second, then goes round, a lap every 1.5 s.
    private func streak(_ t: Double) -> some View {
        let grow = min(1, t / 0.51)
        let a = (0.34 * grow + max(0, t - 0.51) / 1.5).truncatingRemainder(dividingBy: 1)
        let b = a + 0.01 + 0.25 * grow
        let style = StrokeStyle(lineWidth: 4, lineCap: .round)
        let shape = RoundedRectangle(cornerRadius: radius - 1.5, style: .continuous).inset(by: 1.5)
        return ZStack {
            shape.trim(from: a, to: min(1, b)).stroke(Color(hex: 0xFFFBE6), style: style)
            if b > 1 { shape.trim(from: 0, to: b - 1).stroke(Color(hex: 0xFFFBE6), style: style) }
        }
        .shadow(color: Color(hex: 0xFFF1B8), radius: 3)
        .shadow(color: Color(hex: 0xFFB300), radius: 8)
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
