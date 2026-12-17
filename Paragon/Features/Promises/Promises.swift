import SwiftUI
import Observation

// Promises by hand and Atlas's cards on the inbox's rows (founder,
// 2026-11-09): "right click ... add a promise. it should feel very simple.
// WHO WHEN WHAT. adding the promise should clear the conversation from
// inbox". Every rule is the server's (paragon_promise_*): who may take a
// conversation, who may act on a promise, and who sees the row after.

/// What the promise sheet is for.
struct PromiseTarget: Identifiable, Hashable {
    enum Mode: Hashable {
        /// A new promise: WHO, WHEN, WHAT.
        case add
        /// Change… (founder, 2026-11-10: no more "handing" off): WHO, WHEN,
        /// and WHAT for a promise, in one sheet. `owner` is who has it now.
        case change(itemId: String, promise: Bool, due: String?, text: String, owner: String?)
    }

    let threadId: String
    let personId: String?
    let name: String
    var mode: Mode = .add
    /// WHAT filled in ("Follow up with Ryan", after a call). WHO is me either way.
    var prefill: String? = nil

    var id: String {
        switch mode {
        case .add: return "add-\(threadId)"
        case .change(let i, _, _, _, _): return "change-\(i)"
        }
    }

    static func change(_ item: RowItem, thread: String, personId: String?, name: String) -> PromiseTarget {
        PromiseTarget(threadId: item.threadId ?? thread, personId: personId, name: name,
                      mode: .change(itemId: item.id, promise: item.isPromise, due: item.dueAt, text: item.title ?? "", owner: item.ownerId))
    }
}

/// The short line that confirms what just happened ("Promised to Ryan ·
/// due 9:00 am"), over the tab bar for a couple of seconds.
@Observable
@MainActor
final class Toast {
    static let shared = Toast()

    private(set) var text: String?
    private(set) var isError = false
    /// A button on the toast ("Undo"), for something one tap takes back.
    private(set) var actionLabel: String?
    private var action: (() -> Void)?
    private var task: Task<Void, Never>?

    func show(_ text: String, error: Bool = false, action: (label: String, run: () -> Void)? = nil) {
        task?.cancel()
        self.text = text
        isError = error
        actionLabel = action?.label
        self.action = action?.run
        let wait: Double = action != nil ? 6 : (error ? 4 : 2.6)
        task = Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            guard !Task.isCancelled else { return }
            self?.text = nil
            self?.actionLabel = nil
            self?.action = nil
        }
    }

    func runAction() {
        let a = action
        task?.cancel()
        text = nil; actionLabel = nil; action = nil
        a?()
    }
}

struct ToastView: View {
    @State private var toast = Toast.shared

    var body: some View {
        VStack {
            Spacer().allowsHitTesting(false)
            if let t = toast.text {
                HStack(spacing: 7) {
                    Image(systemName: toast.isError ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                        .foregroundStyle(toast.isError ? Theme.rose : Theme.teal)
                    Text(t).font(.system(size: 13.5, weight: .medium)).foregroundStyle(Theme.text)
                        .lineLimit(2).multilineTextAlignment(.leading)
                    if let label = toast.actionLabel {
                        Button(label) { toast.runAction() }
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(Theme.teal)
                            .padding(.leading, 4)
                    }
                }
                .padding(.horizontal, 14).padding(.vertical, 10)
                .background(Capsule().fill(Theme.hover))
                .overlay(Capsule().strokeBorder(Theme.border))
                .shadow(color: .black.opacity(0.35), radius: 10, y: 4)
                .padding(.horizontal, 16).padding(.bottom, 70)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .accessibilityAddTraits(.updatesFrequently)
                // Only a toast with a button takes touches.
                .allowsHitTesting(toast.actionLabel != nil)
            }
        }
        .animation(.snappy, value: toast.text)
    }
}

/// When a promise is due, as people say it: "9:00 am", "tomorrow 9:00 am",
/// "Tue 9:00 am", "Nov 14 9:00 am"; and how far it is from now.
enum DueTime {
    private static let time: DateFormatter = { let f = DateFormatter(); f.dateFormat = "h:mm a"; f.amSymbol = "am"; f.pmSymbol = "pm"; return f }()
    private static let weekday: DateFormatter = { let f = DateFormatter(); f.dateFormat = "EEE"; return f }()
    private static let monthDay: DateFormatter = { let f = DateFormatter(); f.dateFormat = "MMM d"; return f }()

    /// The clock time alone: "9:00 am".
    static func clock(_ d: Date) -> String { time.string(from: d) }

    static func label(_ d: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(d) { return time.string(from: d) }
        if cal.isDateInTomorrow(d) { return "tomorrow \(time.string(from: d))" }
        if d.timeIntervalSinceNow < 6 * 86_400, d > Date() { return "\(weekday.string(from: d)) \(time.string(from: d))" }
        return "\(monthDay.string(from: d)) \(time.string(from: d))"
    }

    /// Short (founder, 2026-11-10): "in 25m", "in 3h", "40m late", "4h late", "2d late".
    static func relative(_ s: String?, now: Date = Date()) -> String {
        guard let d = Stamp.date(s) else { return "" }
        let mins = Int((abs(d.timeIntervalSince(now)) / 60).rounded())
        let span = Stamp.compact(mins)
        if d <= now { return mins < 1 ? "now" : "\(span) late" }
        return mins < 1 ? "now" : "in \(span)"
    }

    static func color(_ s: String?) -> Color {
        guard let d = Stamp.date(s) else { return Theme.muted }
        if d <= Date() { return Theme.rose }
        return d.timeIntervalSinceNow < 15 * 60 ? Theme.amber : Theme.muted
    }
}

/// The promise picker "3b" (owner, 2026-12-15, design 3 "two panes" with more times; the desktop's
/// `moreChoices()` in web/src/screens/inbox/Promises.tsx, 2026-12-16): the server's quick WHENs plus
/// exact times so each column has about eight: In 15 minutes; the next work day at 8, 11 (Late morning),
/// noon, 4 and 5; the work day after it, Friday and three months out at 9. Our day ends at 5 pm
/// (owner, 2026-12-15: "nothing at 6 or 8 pm ... 5 pm is the latest"): a Today or next-day time past
/// 5 pm is shown greyed and cannot be picked. Each column runs in time order. The added times are
/// `local:` hints, saved as their exact time, never sent as a hint.
enum PromiseTimes {
    static let groups = ["today", "tomorrow", "later"]
    private static let dayEndMinutes = 17 * 60
    private static let weekdayLong: DateFormatter = { let f = DateFormatter(); f.dateFormat = "EEEE"; return f }()
    private static let weekdayDay: DateFormatter = { let f = DateFormatter(); f.dateFormat = "EEE d"; return f }()
    private static let laterDay: DateFormatter = { let f = DateFormatter(); f.dateFormat = "EEE, MMM d"; return f }()

    static func group(_ c: PromiseChoice) -> String {
        let g = c.group ?? "later"
        return groups.contains(g) ? g : "later"
    }

    static func isLocal(_ c: PromiseChoice?) -> Bool { c?.hint.hasPrefix("local:") == true }

    private static func afterHours(_ d: Date) -> Bool {
        let c = Calendar.current.dateComponents([.hour, .minute], from: d)
        return (c.hour ?? 0) * 60 + (c.minute ?? 0) > dayEndMinutes
    }

    private static func on(_ day: Date, _ h: Int) -> Date {
        Calendar.current.date(bySettingHour: h, minute: 0, second: 0, of: day) ?? day
    }

    private static func nextWorkDay(after d: Date) -> Date {
        let cal = Calendar.current
        var x = cal.date(byAdding: .day, value: 1, to: d) ?? d.addingTimeInterval(86_400)
        while cal.isDateInWeekend(x) { x = cal.date(byAdding: .day, value: 1, to: x) ?? x.addingTimeInterval(86_400) }
        return x
    }

    /// The server's list ("Now" first) with the extra times, in column and time order, and which
    /// ones are greyed out (past 5 pm).
    static func more(_ list: [PromiseChoice], now: Date = Date()) -> (list: [PromiseChoice], off: Set<String>) {
        let cal = Calendar.current
        let serverNext = list.first { group($0) == "tomorrow" && Stamp.date($0.dueAt) != nil }
        let nd = Stamp.date(serverNext?.dueAt) ?? nextWorkDay(after: now)
        let ndWord = cal.isDateInTomorrow(nd) ? "Tomorrow" : weekdayLong.string(from: nd)
        let after = nextWorkDay(after: nd)
        var fri = after
        while cal.component(.weekday, from: fri) != 6 { fri = cal.date(byAdding: .day, value: 1, to: fri) ?? fri.addingTimeInterval(86_400) }
        var in3m = cal.date(byAdding: .month, value: 3, to: now) ?? now
        while cal.isDateInWeekend(in3m) { in3m = cal.date(byAdding: .day, value: 1, to: in3m) ?? in3m.addingTimeInterval(86_400) }

        var add: [PromiseChoice] = []
        func push(_ hint: String, _ label: String, _ g: String, _ d: Date) {
            guard d > now else { return }
            add.append(PromiseChoice(hint: hint, label: label, group: g, exact: true,
                                     dueAt: API.iso.string(from: d), when: DueTime.label(d), why: nil, key: nil))
        }
        push("local:m15", "In 15 minutes", "today", now.addingTimeInterval(15 * 60))
        push("local:nd8", "\(ndWord) 8 am", "tomorrow", on(nd, 8))
        push("local:nd11", "Late morning", "tomorrow", on(nd, 11))
        push("local:nd12", "\(ndWord) noon", "tomorrow", on(nd, 12))
        push("local:nd16", "\(ndWord) 4 pm", "tomorrow", on(nd, 16))
        push("local:nd17", "\(ndWord) 5 pm", "tomorrow", on(nd, 17))
        push("local:after9", "\(weekdayLong.string(from: after)) 9 am", "later", on(after, 9))
        if !cal.isDate(fri, inSameDayAs: after) { push("local:fri9", "Friday 9 am", "later", on(fri, 9)) }
        push("local:3m", "In 3 months", "later", on(in3m, 9))

        func near(_ a: PromiseChoice, _ b: PromiseChoice) -> Bool {
            guard let x = Stamp.date(a.dueAt), let y = Stamp.date(b.dueAt) else { return false }
            return abs(x.timeIntervalSince(y)) < 60
        }
        let all = list + add.filter { x in !list.contains { group($0) == group(x) && near($0, x) } }
        func t(_ c: PromiseChoice) -> Double {
            if c.hint == "local:now" { return -Double.greatestFiniteMagnitude }
            return Stamp.date(c.dueAt)?.timeIntervalSince1970 ?? Double.greatestFiniteMagnitude
        }
        let sorted = groups.flatMap { g in all.filter { group($0) == g }.sorted { t($0) < t($1) } }
        var off: Set<String> = []
        for c in sorted where c.hint != "local:now" && group(c) != "later" {
            guard let d = Stamp.date(c.dueAt) else { continue }
            if afterHours(d) || (group(c) == "today" && !cal.isDate(d, inSameDayAs: now)) { off.insert(c.hint) }
        }
        return (sorted, off)
    }

    /// A column's head: "Today Wed 17", "Tomorrow Thu 18" (or "Monday Mon 21"), "Later".
    static func head(_ g: String, _ list: [PromiseChoice]) -> (name: String, date: String) {
        let first = list.first { group($0) == g && $0.hint != "local:now" && Stamp.date($0.dueAt) != nil }
        let d = Stamp.date(first?.dueAt)
        switch g {
        case "today": return ("Today", weekdayDay.string(from: Date()))
        case "tomorrow":
            guard let d else { return ("Tomorrow", "") }
            return (Calendar.current.isDateInTomorrow(d) ? "Tomorrow" : weekdayLong.string(from: d), weekdayDay.string(from: d))
        default: return ("Later", "")
        }
    }

    /// The second line of a time: the clock time ("≈" when Atlas places it), the day for Later.
    static func time(_ c: PromiseChoice, off: Bool) -> String {
        if c.hint == "local:now" { return DueTime.clock(Date()) }
        guard let d = Stamp.date(c.dueAt) else { return "Atlas places it" }
        if off { return "after 5 pm" }
        let exact = c.exact == true
        if group(c) == "later" { return laterDay.string(from: d) + (exact ? ", \(DueTime.clock(d))" : "") }
        return (exact ? "" : "≈ ") + DueTime.clock(d)
    }
}

/// Instant (founder, 2026-11-09: "it should APPEAR instant"): what was just
/// done here, hidden from every list the moment it is tapped, so it cannot be
/// tapped twice. A refusal takes it back out. Read anywhere (the models'
/// `rowItems`); `InboxModel.localTick` makes the screens redraw.
final class GoneIDs: @unchecked Sendable {
    static let shared = GoneIDs()
    private let lock = NSLock()
    private var ids: Set<String> = []
    func contains(_ id: String) -> Bool { lock.lock(); defer { lock.unlock() }; return ids.contains(id) }
    @MainActor func hide(_ id: String) { lock.lock(); ids.insert(id); lock.unlock(); InboxModel.shared.localTick += 1 }
    @MainActor func putBack(_ id: String) { lock.lock(); ids.remove(id); lock.unlock(); InboxModel.shared.localTick += 1 }
}

/// Later (founder, 2026-11-09: "if i schedule it for 9am tomorrow ... it
/// should naturally release"): a promise added or moved here to a later time
/// takes its conversation out of Waiting at once, and a moved item is off its
/// row until its new time. The server agrees on its next read; anything new on
/// the conversation after the mark brings it back.
final class LaterMarks: @unchecked Sendable {
    static let shared = LaterMarks()
    private let lock = NSLock()
    private var threads: [String: Date] = [:]
    private var items: [String: Date] = [:]
    /// A promise on `thread` (and item `id`, when moved) is now due at `due`.
    @MainActor func mark(thread: String?, item: String? = nil, due: Date) {
        guard due.timeIntervalSinceNow >= 120 else { return }
        lock.lock()
        if let t = thread { threads[t] = Date() }
        if let i = item { items[i] = due }
        lock.unlock()
        InboxModel.shared.localTick += 1
    }
    @MainActor func unmark(thread: String?, item: String? = nil) {
        lock.lock()
        if let t = thread { threads[t] = nil }
        if let i = item { items[i] = nil }
        lock.unlock()
        InboxModel.shared.localTick += 1
    }
    /// The new time of an item moved here, if any.
    func due(_ item: String) -> Date? { lock.lock(); defer { lock.unlock() }; return items[item] }
    /// Set for later here, with nothing new on the row since.
    func hides(_ q: QueueItem) -> Bool {
        lock.lock(); defer { lock.unlock() }
        let last = Stamp.date(q.lastActivityAt) ?? .distantPast
        return (q.threads ?? []).contains { t in threads[t.id].map { last <= $0 } ?? false }
    }
}

/// Done (kept), Not needed (dismissed), for a promise or any other card.
/// Instant: gone at once, the call behind it, back with the reason on a no.
enum ItemActions {
    @MainActor
    static func done(_ id: String, promise: Bool, onDone: @escaping () -> Void) {
        guard !GoneIDs.shared.contains(id) else { return }
        GoneIDs.shared.hide(id)
        Toast.shared.show(promise ? "Promise kept" : "Done")
        Task {
            do {
                if promise { try await API.promiseDone(id, outcome: "kept") }
                else { try await API.atlasCardAct(id, action: "done") }
                onDone()
            } catch { GoneIDs.shared.putBack(id); Toast.shared.show(error.localizedDescription, error: true) }
        }
    }

    @MainActor
    static func notNeeded(_ id: String, promise: Bool, onDone: @escaping () -> Void) {
        guard !GoneIDs.shared.contains(id) else { return }
        GoneIDs.shared.hide(id)
        Toast.shared.show("Cleared: not needed")
        Task {
            do {
                if promise { try await API.promiseDone(id, outcome: "dismissed") }
                else { try await API.atlasCardAct(id, action: "release", note: "Not needed") }
                onDone()
            } catch { GoneIDs.shared.putBack(id); Toast.shared.show(error.localizedDescription, error: true) }
        }
    }
}

/// The three actions on a row's card or promise, for a context menu: Done,
/// Not needed, Change… (WHO, WHEN, WHAT; no separate hand off).
struct ItemMenu: View {
    let item: RowItem
    let thread: String
    let personId: String?
    let name: String
    let open: (PromiseTarget) -> Void
    let changed: () -> Void

    var body: some View {
        Button { ItemActions.done(item.id, promise: item.isPromise, onDone: changed) } label: {
            Label("Done", systemImage: "checkmark.circle")
        }
        Button { ItemActions.notNeeded(item.id, promise: item.isPromise, onDone: changed) } label: {
            Label("Not needed", systemImage: "xmark.circle")
        }
        Button { open(.change(item, thread: thread, personId: personId, name: name)) } label: {
            Label("Change…", systemImage: "clock.arrow.circlepath")
        }
    }
}

/// WHO, WHEN, WHAT in one small sheet.
struct PromiseSheet: View {
    let target: PromiseTarget
    /// Called after a save, with who now owns it (nil = unchanged or me).
    let onSaved: (_ owner: PromisePerson?) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var people: [PromisePerson] = []
    @State private var peopleLoaded = false
    @State private var owner: String?
    @State private var due: Date
    @State private var text: String
    @State private var busy = false
    @State private var error: String?
    @FocusState private var whatFocused: Bool
    /// A vague WHEN ("soon", "today", "this_week") that Atlas places; nil = `due`.
    @State private var vague: String?
    @State private var slot: PromiseSlot?
    @State private var slotLoading = false
    @State private var slotError: String?
    /// The quick WHENs (`paragon_promise_choices`, in the line's hours); nil
    /// while loading. An older server without them gets the old chips.
    @State private var choices: [PromiseChoice]?
    @State private var choicesFailed = false
    @State private var choice: PromiseChoice?
    /// The times past 5 pm, shown greyed (`PromiseTimes.more`).
    @State private var offHints: Set<String> = []
    /// "Another date and time": the date picker, opened by hand.
    @State private var showOther = false
    @State private var picked = false
    /// The conversation's open promise, when Add finds one (founder,
    /// 2026-11-10: one promise per conversation, ever). Saving changes it:
    /// the server turns a second promise into a change of the first.
    @State private var existing: ThreadPromise?

    init(target: PromiseTarget, onSaved: @escaping (_ owner: PromisePerson?) -> Void) {
        self.target = target
        self.onSaved = onSaved
        switch target.mode {
        case .change(_, _, let d, let t, let o):
            // As it stands (late or not): WHEN is only sent when it is changed.
            _due = State(initialValue: Stamp.date(d) ?? Self.inAnHour())
            _text = State(initialValue: t)
            _owner = State(initialValue: o)
        default:
            _due = State(initialValue: Self.inAnHour())
            _text = State(initialValue: target.prefill ?? "")
        }
    }

    private let showsWho = true
    private let showsWhen = true
    private var showsWhat: Bool {
        switch target.mode {
        case .add: return true
        case .change(_, let promise, _, _, _): return promise
        }
    }

    private var title: String {
        switch target.mode {
        case .add: return existing != nil ? "Change promise" : "Add promise"
        case .change(_, let promise, _, _, _): return promise ? "Change promise" : "Change…"
        }
    }

    private var trimmed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var canSave: Bool {
        if busy { return false }
        switch target.mode {
        case .add: return owner != nil && !trimmed.isEmpty && trimmed.count <= 200
        case .change(_, let promise, _, _, _): return !promise || (!trimmed.isEmpty && trimmed.count <= 200)
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if showsWho { who }
                    if showsWhen { when }
                    if showsWhat { what }
                    if let error { Text(error).font(.meta).foregroundStyle(Theme.rose) }
                }
                .padding(16)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Theme.bg)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(busy ? "Saving…" : "Save") { save() }.disabled(!canSave)
                }
            }
        }
        .presentationDetents(showsWho && showsWhen ? [.large] : [.medium, .large])
        .presentationBackground(Theme.bg)
        .task { await findExisting(); if showsWho { await loadPeople() } }
        // Where Atlas would put it, again whenever WHO changes.
        .task(id: "\(vague ?? "")|\(owner ?? "")") { await loadSlot() }
        // The quick WHENs, again whenever WHO changes (Atlas places around their promises).
        .task(id: owner ?? "") { await loadChoices() }
    }

    private func loadChoices() async {
        let ownerArg: String?
        let promiseId: String?
        switch target.mode {
        case .add:
            guard owner != nil else { return }
            ownerArg = people.first { $0.id == owner }?.isMe == true ? nil : owner
            promiseId = nil
        case .change(let id, _, _, _, let had):
            ownerArg = owner != had ? owner : nil
            promiseId = id
        }
        do {
            let cs = try await API.promiseChoices(thread: target.threadId, owner: ownerArg, promise: promiseId)
            // "Now" first, as on the desktop (founder, 2026-11-11; owner, 2026-12-10): due the moment it is saved.
            // Then the extra times of the picker 3b, in three columns (owner, 2026-12-16).
            let m = cs.isEmpty ? (list: cs, off: Set<String>()) : PromiseTimes.more([Self.nowChoice] + cs)
            choices = m.list
            offHints = m.off
            choicesFailed = cs.isEmpty
            if let c = choice, let same = m.list.first(where: { $0.hint == c.hint }), !m.off.contains(same.hint) { pick(same, byHand: false) }
            else if isAdd && !picked, let first = cs.first(where: { !m.off.contains($0.hint) }) { pick(first, byHand: false) }
        } catch {
            if !Task.isCancelled { choicesFailed = true }
        }
    }

    /// "Now": local, never sent as a hint; saved as the time Save is tapped.
    private static let nowChoice = PromiseChoice(hint: "local:now", label: "Now", group: "today", exact: true,
                                                 dueAt: nil, when: "Now", why: nil, key: nil)

    private func pick(_ c: PromiseChoice, byHand: Bool = true) {
        guard !offHints.contains(c.hint) else { return }
        choice = c
        vague = nil
        if c.hint == Self.nowChoice.hint { due = Date() }
        if let d = Stamp.date(c.dueAt) { due = d }
        if byHand { picked = true }
    }

    private var isAdd: Bool { if case .add = target.mode { return true }; return false }

    private func loadSlot() async {
        guard let hint = vague, owner != nil else { slot = nil; slotError = nil; return }
        let chosen = people.first { $0.id == owner }
        slotLoading = true
        slot = nil; slotError = nil
        do { slot = try await API.promiseSlot(thread: target.threadId, owner: chosen?.isMe == true ? nil : owner, hint: hint) }
        catch { if !Task.isCancelled { slotError = error.localizedDescription } }
        slotLoading = false
    }

    // MARK: WHO

    private var who: some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionLabel("Who")
            VStack(spacing: 0) {
                if !peopleLoaded {
                    HStack { Spacer(); ProgressView().tint(Theme.muted); Spacer() }.padding(.vertical, 14)
                } else if people.isEmpty {
                    Text("Nobody on the team can take this one.").font(.meta).foregroundStyle(Theme.muted)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(12)
                }
                ForEach(Array(people.enumerated()), id: \.element.id) { i, p in
                    if i > 0 { Rectangle().fill(Theme.border).frame(height: 1).padding(.leading, 50) }
                    personRow(p)
                }
            }
            .card()
        }
    }

    private func personRow(_ p: PromisePerson) -> some View {
        let able = p.canTake != false
        let chosen = owner == p.id
        return Button { if able { owner = p.id } } label: {
            HStack(spacing: 10) {
                Face(name: p.name, url: p.photoUrl, size: 28)
                VStack(alignment: .leading, spacing: 1) {
                    Text(p.isMe == true ? "\(p.name) (you)" : p.name)
                        .font(.uiMedium).foregroundStyle(able ? Theme.text : Theme.muted).lineLimit(1)
                    if !able, let w = p.whyNot, !w.isEmpty {
                        Text(String(w.prefix(1).uppercased() + w.dropFirst())).font(.meta).foregroundStyle(Theme.muted).lineLimit(1)
                    }
                    // Names only, never a role (founder, 2026-11-10).
                }
                Spacer(minLength: 4)
                Image(systemName: chosen ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 18)).foregroundStyle(chosen ? Theme.teal : Theme.border)
                    .opacity(able ? 1 : 0.4)
            }
            .padding(.horizontal, 12).padding(.vertical, 9)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!able)
        .accessibilityAddTraits(chosen ? .isSelected : [])
        .accessibilityHint(able ? "" : (p.whyNot ?? "Can't take this one"))
    }

    // MARK: WHEN

    private struct Chip: Identifiable { let id: String; let label: String; let date: Date }

    private var chips: [Chip] {
        var out = [Chip(id: "now", label: "Now", date: Date()), Chip(id: "1h", label: "In 1 hour", date: Self.inAnHour())]
        let cal = Calendar.current, now = Date()
        if let four = cal.date(bySettingHour: 16, minute: 0, second: 0, of: now), four > now.addingTimeInterval(10 * 60) {
            out.append(Chip(id: "4pm", label: "4 PM today", date: four))
        }
        if let tomorrow = cal.date(byAdding: .day, value: 1, to: now),
           let nine = cal.date(bySettingHour: 9, minute: 0, second: 0, of: tomorrow) {
            out.append(Chip(id: "9am", label: "Tomorrow 9 AM", date: nine))
        }
        return out
    }

    /// The vague WHEN chips (founder, 2026-11-09): Atlas picks the time.
    private static let vagueChips: [(hint: String, label: String)] = [("soon", "Soon"), ("today", "Today"), ("this_week", "This week")]

    private var whenTrailing: String {
        if let c = choice, let w = c.when { return c.exact == true ? w : "Atlas: \(w)" }
        return vague == nil ? DueTime.label(due) : (slot?.label.map { "Atlas: \($0)" } ?? "Atlas picks")
    }

    /// The picker 3b (owner, 2026-12-16; the desktop's `WhenPicker`): three columns, Today, the next
    /// work day and Later, each time with its clock time under it, in time order. On a phone they sit
    /// side by side under WHO (the desktop's two panes, stacked). Violet = Atlas places it; past 5 pm
    /// is greyed and cannot be picked.
    private var quick: some View {
        let all = choices ?? []
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 6) {
                ForEach(PromiseTimes.groups, id: \.self) { g in
                    let list = all.filter { PromiseTimes.group($0) == g }
                    if !list.isEmpty {
                        let h = PromiseTimes.head(g, all)
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(alignment: .firstTextBaseline, spacing: 4) {
                                Text(h.name).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(Theme.text)
                                if !h.date.isEmpty { Text(h.date).font(.system(size: 11)).foregroundStyle(Theme.muted) }
                            }
                            .lineLimit(1).minimumScaleFactor(0.8)
                            .padding(.horizontal, 6).padding(.bottom, 4)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .overlay(alignment: .bottom) { Rectangle().fill(Theme.border).frame(height: 1) }
                            ForEach(list, id: \.hint) { c in choiceChip(c) }
                        }
                        .frame(maxWidth: .infinity, alignment: .top)
                    }
                }
            }
            if let c = choice, c.exact != true {
                Group {
                    if let w = c.when, !w.isEmpty {
                        let why = (c.why ?? "").isEmpty ? "" : " · \(c.why ?? "")"
                        Text("Atlas: \(w)\(why)").font(.meta).foregroundStyle(Theme.secondary)
                    } else if let w = c.why, !w.isEmpty {
                        Text(w).font(.meta).foregroundStyle(Theme.muted)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func choiceChip(_ c: PromiseChoice) -> some View {
        let on = choice?.hint == c.hint
        let off = offHints.contains(c.hint)
        let vagueOne = c.exact != true
        let tint = vagueOne ? Theme.violet : Theme.teal
        return Button { pick(c) } label: {
            VStack(alignment: .leading, spacing: 1) {
                Text(c.label).font(.system(size: 12.5, weight: .semibold)).lineLimit(2)
                    .foregroundStyle(off ? Theme.muted : (on ? tint : Theme.text))
                Text(PromiseTimes.time(c, off: off)).font(.system(size: 11)).monospacedDigit().lineLimit(1)
                    .minimumScaleFactor(0.85)
                    .foregroundStyle(on ? Theme.text : Theme.muted)
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, minHeight: 42, alignment: .leading)
            .padding(.horizontal, 7).padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(on ? tint.opacity(0.16) : .clear))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(on ? tint.opacity(0.6) : (off ? Theme.border : (vagueOne ? Theme.violet.opacity(0.25) : .clear)),
                              style: StrokeStyle(lineWidth: 1, dash: off ? [3, 3] : [])))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(off)
        .accessibilityLabel("\(c.label), \(PromiseTimes.time(c, off: off))")
        .accessibilityHint(off ? "After 5 pm, our day is over by then" : "")
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private var when: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionLabel("When", trailing: whenTrailing)
            if choices != nil && !choicesFailed {
                quick
            } else if choices == nil && !choicesFailed {
                HStack { Spacer(); ProgressView().tint(Theme.muted); Spacer() }.padding(.vertical, 6)
            } else {
                oldChips
            }
            if showOther || choicesFailed {
                DatePicker("Pick a time", selection: Binding(get: { due }, set: { due = $0; vague = nil; choice = nil; picked = true }), in: min(due, Date())...Date().addingTimeInterval(364 * 86_400))
                    .font(.ui).foregroundStyle(Theme.secondary)
                    .tint(Theme.teal)
            } else if choices != nil {
                Button { withAnimation(.snappy) { showOther = true } } label: {
                    HStack(spacing: 7) {
                        Image(systemName: "calendar.badge.clock").font(.system(size: 13))
                        Text("Another date and time").font(.system(size: 13, weight: .medium))
                    }
                    .foregroundStyle(Theme.secondary)
                    .padding(.horizontal, 12).frame(height: 36)
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Theme.border, style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    /// Only while the server cannot list the quick WHENs.
    private var oldChips: some View {
        VStack(alignment: .leading, spacing: 8) {
            if isAdd {
                HStack(spacing: 6) {
                    ForEach(Self.vagueChips, id: \.hint) { c in
                        let on = vague == c.hint
                        Button { vague = c.hint } label: {
                            Text(c.label).font(.system(size: 13, weight: .medium)).lineLimit(1)
                                .foregroundStyle(on ? Theme.violet : Theme.text)
                                .padding(.horizontal, 10).frame(height: 32)
                                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(on ? Theme.violet.opacity(0.16) : Theme.hover))
                                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(on ? Theme.violet.opacity(0.5) : Theme.violet.opacity(0.25)))
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint("Atlas picks the time, around your other promises")
                    }
                }
                if vague != nil {
                    Group {
                        if let s = slot {
                            VStack(alignment: .leading, spacing: 2) {
                                if let l = s.label { Text("Atlas: \(l)").font(.metaMedium).foregroundStyle(Theme.text) }
                                if let w = s.why { Text(w).font(.meta).foregroundStyle(Theme.muted) }
                            }
                        } else if let e = slotError {
                            Text("Could not place it: \(e)").font(.meta).foregroundStyle(Theme.rose)
                        } else if slotLoading {
                            Text("Atlas is placing it…").font(.meta).foregroundStyle(Theme.muted)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            HStack(spacing: 6) {
                ForEach(chips) { c in
                    let on = vague == nil && abs(c.date.timeIntervalSince(due)) < 60
                    Button { vague = nil; due = c.date } label: {
                        Text(c.label).font(.system(size: 13, weight: .medium)).lineLimit(1)
                            .foregroundStyle(on ? Theme.teal : Theme.text)
                            .padding(.horizontal, 10).frame(height: 32)
                            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(on ? Theme.teal.opacity(0.16) : Theme.hover))
                            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(on ? Theme.teal.opacity(0.5) : .clear))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: WHAT

    private var what: some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionLabel("What", trailing: trimmed.count > 160 ? "\(trimmed.count)/200" : nil)
            TextField("", text: $text, prompt: Text("Send the quote, call back about the install…").foregroundStyle(Theme.muted), axis: .vertical)
                .lineLimit(1...4)
                .font(.ui).foregroundStyle(Theme.text)
                .focused($whatFocused)
                .submitLabel(.done)
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 12).fill(Theme.input))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(whatFocused ? Theme.cyan.opacity(0.6) : Theme.inputBorder))
                .onChange(of: text) { _, t in if t.count > 200 { text = String(t.prefix(200)) } }
        }
    }

    // MARK: Saving

    private static func inAnHour() -> Date {
        // On the minute, so the chip and the picker agree.
        let d = Date().addingTimeInterval(3600)
        return Calendar.current.date(bySetting: .second, value: 0, of: d) ?? d
    }

    /// Add on a conversation that has a promise open: it is that one's sheet.
    private func findExisting() async {
        guard isAdd, let ps = try? await API.threadPromises(target.threadId),
              let p = ps.first(where: { $0.isOpen && ($0.kind ?? "promise") == "promise" }) else { return }
        existing = p
        if target.prefill == nil { text = p.what }
        if let d = Stamp.date(p.dueAt), d > Date() { due = d; picked = true }
    }

    private func loadPeople() async {
        do {
            people = try await API.promisePeople(thread: target.threadId)
            if case .add = target.mode, let had = existing?.memberId, people.contains(where: { $0.id == had }) {
                owner = had
            } else if case .add = target.mode {
                owner = people.first { $0.isMe == true && $0.canTake != false }?.id
                    ?? people.first { $0.canTake != false }?.id
            }
            error = nil
        } catch { self.error = "Could not load the team: \(error.localizedDescription)" }
        peopleLoaded = true
    }

    /// Instant (founder, 2026-11-09): the sheet closes and the toast says it
    /// the moment Save is tapped; the call runs behind it, and a refusal is a
    /// toast with the server's words (the lists read again).
    private func save() {
        var reassigned = false
        busy = true
        error = nil
        let chosen = people.first { $0.id == owner }
        let toOther = chosen != nil && chosen?.isMe != true
        // Now is the moment Save is tapped (its chip was stamped when it was picked).
        let nowPicked = !choicesFailed && choice?.hint == Self.nowChoice.hint
        let text = trimmed, due = nowPicked ? Date() : due, vague = vague, slotLabel = slot?.label, onSaved = onSaved, target = target
        // A quick WHEN the server listed: saved by its hint, so Atlas places a
        // vague one and an exact one is exactly that time. Now is saved as a time.
        // The picker's own extra times (`local:`) are saved as their exact time, as on the desktop.
        let quick = choicesFailed || nowPicked || PromiseTimes.isLocal(choice) ? nil : choice
        let work: () async throws -> Void
        switch target.mode {
        case .add:
            let to = toOther ? owner : nil
            let when = quick?.when ?? (vague == nil ? DueTime.label(due) : (slotLabel ?? "when Atlas places it"))
            Toast.shared.show(toOther ? "Promised to \(chosen!.first) · due \(when)" : "Promised · due \(when)")
            if toOther, let p = target.personId { InboxModel.shared.clear(personId: p) }
            // Later: out of Waiting at once, back when it is due.
            if vague == nil { LaterMarks.shared.mark(thread: target.threadId, due: due) }
            else if !toOther, let p = target.personId { InboxModel.shared.clear(personId: p, follow: false) }
            work = {
                do {
                    if let q = quick { try await API.promiseAddVague(thread: target.threadId, owner: to, hint: q.hint, text: text) }
                    else if let hint = vague { try await API.promiseAddVague(thread: target.threadId, owner: to, hint: hint, text: text) }
                    else { try await API.promiseAdd(thread: target.threadId, owner: to, due: due, text: text) }
                } catch { await MainActor.run { LaterMarks.shared.unmark(thread: target.threadId) }; throw error }
            }
        case .change(let id, let promise, let before, let was, let had):
            let moved = quick != nil || (Stamp.date(before).map { abs($0.timeIntervalSince(due)) >= 60 } ?? true)
            let edited = promise && text != was.trimmingCharacters(in: .whitespacesAndNewlines)
            let newOwner = owner != nil && owner != had ? owner : nil
            guard moved || edited || newOwner != nil else { dismiss(); return }
            if newOwner != nil { reassigned = true }
            Toast.shared.show(newOwner != nil ? (toOther ? "Now \(chosen?.first ?? "theirs")'s" : "It is yours now")
                              : moved ? "Due \(quick?.when ?? DueTime.label(due))" : "Promise updated")
            if newOwner != nil && toOther { GoneIDs.shared.hide(id) }
            // Moved later: off its row, and the conversation out of Waiting, until it is due.
            if moved { LaterMarks.shared.mark(thread: target.threadId, item: id, due: due) }
            // The time and text first, while I can still act on it; then WHO.
            work = {
                do {
                    if let q = quick {
                        try await API.promiseMove(id, hint: q.hint, owner: newOwner)
                        if edited { try await API.promiseUpdate(id, due: nil, text: text) }
                    } else if moved || edited {
                        if promise { try await API.promiseUpdate(id, due: moved ? due : nil, text: edited ? text : nil) }
                        else { try await API.atlasCardAct(id, action: "move", due: API.iso.string(from: due)) }
                    }
                    if let o = newOwner {
                        if promise { try await API.promiseReassign(id, owner: o) }
                        else { try await API.atlasCardHand(id, to: o) }
                    }
                } catch {
                    await MainActor.run {
                        if newOwner != nil && toOther { GoneIDs.shared.putBack(id) }
                        if moved { LaterMarks.shared.unmark(thread: target.threadId, item: id) }
                    }
                    throw error
                }
            }
        }
        dismiss()
        let saidOwner = isAdd || reassigned ? chosen : nil
        Task { @MainActor in
            do { try await work(); onSaved(saidOwner) }
            catch {
                Toast.shared.show(error.localizedDescription, error: true)
                await InboxModel.shared.load()
            }
        }
    }
}

/// The open promises on a conversation, compact, at the top of it.
struct OpenPromises: View {
    let promises: [ThreadPromise]
    let meId: String?
    let open: (ThreadPromise) -> Void
    let changed: () -> Void

    @State private var inbox = InboxModel.shared
    @State private var expanded = false

    /// Calm with many (founder, 2026-11-09): one block, "2 promises · next
    /// due Fri 9:00 am" over the soonest; tap it for the rest. What was just
    /// done here is already gone (`GoneIDs`).
    private var list: [ThreadPromise] {
        _ = inbox.localTick
        return promises.filter { !GoneIDs.shared.contains($0.id) }
            .sorted { (Stamp.date($0.dueAt) ?? .distantFuture) < (Stamp.date($1.dueAt) ?? .distantFuture) }
    }

    var body: some View {
        let all = list
        let rows = all.count > 1 && !expanded ? Array(all.prefix(1)) : all
        VStack(spacing: 0) {
            if all.count > 1 {
                Button { withAnimation(.snappy) { expanded.toggle() } } label: {
                    HStack(spacing: 6) {
                        Text("\(all.count) promises").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.secondary)
                        if let d = Stamp.date(all.first?.dueAt) {
                            Text("· next due \(DueTime.label(d))").font(.system(size: 12))
                                .foregroundStyle(d <= Date() ? Theme.rose : Theme.muted).lineLimit(1)
                        }
                        Spacer(minLength: 4)
                        Image(systemName: expanded ? "chevron.up" : "chevron.down").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.muted)
                    }
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint(expanded ? "Shows only the soonest" : "Shows every promise")
                Rectangle().fill(Theme.violet.opacity(0.18)).frame(height: 1)
            }
            ForEach(Array(rows.enumerated()), id: \.element.id) { i, p in
                if i > 0 { Rectangle().fill(Theme.violet.opacity(0.18)).frame(height: 1) }
                row(p)
            }
        }
        .background(Theme.violet.opacity(0.07))
        .overlay(alignment: .leading) { Rectangle().fill(Theme.violet.opacity(0.8)).frame(width: 2) }
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.border).frame(height: 1) }
        .opacity(all.isEmpty ? 0 : 1)
        .frame(height: all.isEmpty ? 0 : nil)
        .clipped()
    }

    private func row(_ p: ThreadPromise) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "hand.raised.fill").font(.system(size: 11)).foregroundStyle(Theme.violet)
            Text(p.what).font(.system(size: 13)).foregroundStyle(Theme.text).lineLimit(1).truncationMode(.tail)
            // Whose it is, by name (founder, 2026-11-10: never "you" or "team").
            if let m = p.memberId, let n = TeamStore.shared.byId[m]?.name.split(separator: " ").first {
                Text(String(n)).font(.tag).foregroundStyle(Theme.violet)
                    .padding(.horizontal, 5).padding(.vertical, 1)
                    .background(RoundedRectangle(cornerRadius: 5).fill(Theme.violet.opacity(0.16)))
            }
            Spacer(minLength: 4)
            Text(dueText(p)).font(.system(size: 12)).monospacedDigit().foregroundStyle(DueTime.color(p.dueAt)).lineLimit(1)
            Menu {
                Button { ItemActions.done(p.id, promise: true, onDone: changed) } label: { Label("Done", systemImage: "checkmark.circle") }
                Button { ItemActions.notNeeded(p.id, promise: true, onDone: changed) } label: { Label("Not needed", systemImage: "xmark.circle") }
                Button { open(p) } label: { Label("Change…", systemImage: "clock.arrow.circlepath") }
            } label: {
                Image(systemName: "ellipsis").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.secondary)
                    .frame(width: 30, height: 26).contentShape(Rectangle())
            }
            .accessibilityLabel("Promise actions")
        }
        .padding(.leading, 12).padding(.trailing, 6).padding(.vertical, 5)
    }

    private func dueText(_ p: ThreadPromise) -> String {
        guard let d = Stamp.date(p.dueAt) else { return "" }
        return p.isOverdue ? DueTime.relative(p.dueAt) : DueTime.label(d)
    }
}
