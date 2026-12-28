import SwiftUI

/// Gold cards (founder, 2026-11-10: "add golden ones and it should be the
/// email forms ANYTIME we get a form request ... a conversation with a gold
/// background with MOST PRIORITY and its essentially just ready to call").
/// The desktop's `web/src/screens/inbox/Gold.tsx`, the same contract.
///
/// The server files one for every real website form (atlas_tasks kind
/// 'web_form'). It is never a promise: no hand, no violet, no WHO · WHEN ·
/// WHAT. A call that is not answered, or "Try again later", sets it for the
/// next try and the server brings it back; after the last try it is a normal
/// conversation. An older server sends no gold and nothing here shows.
enum Gold {
    /// They did not pick up: out of the inbox now, back for the next try.
    @MainActor
    static func later(_ item: RowItem, personId: String, name: String, changed: @escaping () -> Void) {
        guard !GoneIDs.shared.contains(item.id) else { return }
        GoneIDs.shared.hide(item.id)
        LaterMarks.shared.mark(thread: item.threadId, due: Date().addingTimeInterval(2 * 3600))
        Task {
            do {
                let r = try await API.webFormLater(item.id)
                if r.ended == true {
                    Toast.shared.show("\(first(name)): gold is off. A normal conversation now.")
                } else if let d = Stamp.date(r.dueAt) {
                    Toast.shared.show("\(first(name)) comes back \(DueTime.label(d))")
                }
                changed()
            } catch {
                GoneIDs.shared.putBack(item.id)
                LaterMarks.shared.unmark(thread: item.threadId)
                Toast.shared.show(error.localizedDescription, error: true)
            }
        }
    }

    /// Gold no more: we talked, or it is not a lead.
    @MainActor
    static func done(_ item: RowItem, name: String, changed: @escaping () -> Void) {
        guard !GoneIDs.shared.contains(item.id) else { return }
        GoneIDs.shared.hide(item.id)
        Toast.shared.show("\(first(name)) is a normal conversation now")
        Task {
            do { try await API.webFormDone(item.id); changed() }
            catch { GoneIDs.shared.putBack(item.id); Toast.shared.show(error.localizedDescription, error: true) }
        }
    }

    private static func first(_ name: String) -> String { name.split(separator: " ").first.map(String.init) ?? name }
}

/// A gold card nobody has called yet (Try 1) is orange (owner, 2026-11-19, the desktop's goldTone()), so the untouched
/// leads stand out; from the second try on it is gold. One palette for the row and the panel.
struct GoldTone {
    let main: Color, text: Color, first: Bool
    static func of(_ w: WebForm?) -> GoldTone {
        let first = w != nil && (w?.try ?? 1) <= 1
        return first ? GoldTone(main: Color(hex: 0xFF8A3D), text: Color(hex: 0xFFB27A), first: true)
                     : GoldTone(main: Theme.gold, text: Theme.goldText, first: false)
    }
}

/// The top of a gold conversation: the form and a big Call.
struct GoldPanel: View {
    let item: RowItem
    let form: WebForm?
    let name: String
    let canCall: Bool
    let call: () -> Void
    let later: () -> Void
    let done: () -> Void

    private var f: WebForm.Form? { form?.form }
    /// "Just Glass · quote form".
    private var place: String {
        [form?.brand ?? f?.site, form?.formName.map { "\($0) form" }].compactMap { $0 }.joined(separator: " · ")
    }

    var body: some View {
        let tone = GoldTone.of(form)
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(tone.first ? "NEW WEBSITE LEAD · NOT CALLED YET" : "NEW WEBSITE LEAD").font(.tag).tracking(0.6).foregroundStyle(.white)
                if let w = form {
                    Text(w.label).font(.tag).foregroundStyle(.white)
                        .padding(.horizontal, 6).padding(.vertical, 1)
                        .background(Capsule().fill(Color.black.opacity(0.28)))
                }
                Spacer(minLength: 4)
                if let s = f?.submittedAt { Text("\(Stamp.span(s)) ago").font(.meta).foregroundStyle(.white.opacity(0.92)) }
            }
            if !place.isEmpty { Text(place).font(.meta).foregroundStyle(.white.opacity(0.92)) }
            if let w = f?.wants, !w.isEmpty {
                Text(w).font(.fig(16, weight: .medium)).foregroundStyle(.white)
            }
            if let m = f?.message, !m.isEmpty, m != f?.wants {
                Text(m).font(.ui).foregroundStyle(.white.opacity(0.92)).lineLimit(3)
            }
            VStack(alignment: .leading, spacing: 3) {
                if let p = f?.phone { detail("phone", p) }
                if let e = f?.email { detail("envelope", e) }
                if let a = f?.address { detail("mappin.and.ellipse", a) }
                ForEach(Array((f?.fields?.items ?? []).filter { $0.value != f?.wants }.prefix(6).enumerated()), id: \.offset) { _, x in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(x.label).font(.meta).foregroundStyle(.white.opacity(0.92))
                        Text(x.value).font(.meta).foregroundStyle(.white).lineLimit(1)
                    }
                }
            }
            if f?.textsOk == false {
                Label("They did not agree to texts on the form: call or email.", systemImage: "exclamationmark.bubble")
                    .font(.meta).foregroundStyle(.white.opacity(0.92))
            }
            Button(action: call) {
                Label("Call \(name.split(separator: " ").first.map(String.init) ?? name)", systemImage: "phone.fill")
                    .font(.fig(17, weight: .semibold))
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .foregroundStyle(Color(hex: 0x2B1600))
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white))
            }
            .buttonStyle(.plain)
            .disabled(!canCall).opacity(canCall ? 1 : 0.45)
            .accessibilityLabel("Call \(name)")
            HStack {
                Button("Try again later", action: later).font(.metaMedium).foregroundStyle(.white.opacity(0.92))
                Spacer()
                Button("Not gold any more", action: done).font(.meta).foregroundStyle(.white.opacity(0.92))
            }
            .buttonStyle(.plain)
        }
        .padding(14)
        .background(CardFill(kind: tone.first ? .new : .retry, iconSize: 104, reach: 2.2))
        .padding(.horizontal, 12).padding(.top, 8).padding(.bottom, 6)
    }

    private func detail(_ symbol: String, _ text: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol).font(.system(size: 11)).foregroundStyle(.white.opacity(0.92)).frame(width: 14)
            Text(text).font(.meta).foregroundStyle(.white.opacity(0.92)).lineLimit(1).textSelection(.enabled)
        }
    }
}
