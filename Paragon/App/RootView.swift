import SwiftUI

struct RootView: View {
    @Environment(Session.self) private var session
    @Environment(Router.self) private var router
    @Environment(CallManager.self) private var calls
    @State private var reconnectingShown = false

    private var wallTitle: String { "Call \(calls.wallAsk?.name ?? "them") anyway?" }
    private var wallMessage: String {
        guard let w = calls.wallAsk else { return "" }
        let first = w.name.split(separator: " ").first.map(String.init) ?? "this person"
        let other = w.spokeFor.filter { $0 != w.brand }
        let spoke = other.isEmpty ? "for another branch" : "for \(other.joined(separator: ", "))"
        return "You have already talked with \(first) \(spoke)" + (w.brand.map { ", so \($0) is walled off for you." } ?? ".")
    }

    var body: some View {
        ZStack {
            Theme.bg.ignoresSafeArea()
            switch session.state {
            case .loading:
                VStack(spacing: 14) { AtlasRing(size: 28, spinning: true); Text("Paragon").font(.uiMedium).foregroundStyle(Theme.muted) }
            case .signedOut:
                SignInView()
            case .notMember(let email):
                NotMemberView(email: email)
            case .ready:
                MainTabs()
            }
        }
        .overlay(alignment: .top) {
            if reconnectingShown {
                HStack(spacing: 6) {
                    Circle().fill(Theme.amber).frame(width: 6, height: 6)
                    Text("Reconnecting…").font(.meta).foregroundStyle(Theme.secondary)
                }
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(Capsule().fill(Theme.card))
                .overlay(Capsule().stroke(Theme.border, lineWidth: 1))
                .padding(.top, 6)
                .allowsHitTesting(false)
                .transition(.opacity)
                .accessibilityLabel("Reconnecting")
            }
        }
        .animation(.easeOut(duration: 0.2), value: reconnectingShown)
        // Only trouble that lasts three seconds shows: one slow request the next one answers is not news.
        .task(id: session.reconnecting) {
            guard session.reconnecting else { reconnectingShown = false; return }
            try? await Task.sleep(for: .seconds(3))
            if !Task.isCancelled, session.reconnecting { reconnectingShown = true }
        }
        .task { await session.restore() }
        .fullScreenCover(isPresented: Binding(get: { calls.active != nil && calls.showScreen }, set: { calls.showScreen = $0 })) {
            CallScreen()
        }
        // The wall, asked before a call dials (owner, 2026-11-23).
        .confirmationDialog(wallTitle, isPresented: Binding(get: { calls.wallAsk != nil }, set: { shown in
                                if !shown { DispatchQueue.main.async { if calls.wallAsk != nil { calls.answerWall(forever: nil) } } } }),
                            titleVisibility: .visible) {
            Button("Call anyway") { calls.answerWall(forever: false) }
            Button("Call, never ask again for them") { calls.answerWall(forever: true) }
            Button("Cancel", role: .cancel) { calls.answerWall(forever: nil) }
        } message: {
            Text(wallMessage)
        }
    }
}

struct MainTabs: View {
    @Environment(Router.self) private var router
    @Environment(CallManager.self) private var calls
    @Environment(Session.self) private var session
    @MainActor private var team: TeamModel { TeamModel.shared }
    @MainActor private var inbox: InboxModel { InboxModel.shared }
    @MainActor private var keyboard: KeyboardWatcher { KeyboardWatcher.shared }
    /// The promise sheet the after-call banner opens.
    @State private var followUp: PromiseTarget?

    var body: some View {
        @Bindable var router = router
        VStack(spacing: 0) {
            if calls.active != nil && !calls.showScreen { CallBar() }
            else if calls.active == nil, let e = calls.ended { CallFollowUpBar(ended: e) { followUp = $0 } }
            // The system's bar is hidden on every screen (hidesSystemTabBar);
            // ParagonTabBar below is the one people see.
            TabView(selection: $router.tab) {
                InboxView().hidesSystemTabBar().tag(Router.Tab.inbox)
                // Not on the tab bar any more (founder, 2026-11-11): my line is
                // the inbox's Personal filter; this page is a teammate's line.
                PersonalView().hidesSystemTabBar().tag(Router.Tab.personal)
                TeamView().hidesSystemTabBar().tag(Router.Tab.team)
                SettingsView().hidesSystemTabBar().tag(Router.Tab.settings)
            }
            if showsBar {
                ParagonTabBar(items: items, selection: $router.tab)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeOut(duration: 0.2), value: showsBar)
        // "Promised to Ryan · due 9:00 am" and the like.
        .overlay { ToastView() }
        .animation(.easeOut(duration: 0.2), value: calls.ended)
        .sheet(item: $followUp) { t in PromiseSheet(target: t) { _ in Task { await inbox.load() } } }
        .task { await inbox.poll() }
        .task { await team.poll() }
        .task { await TeamStore.shared.poll() }
        .onAppear { if let me = session.me { Presence.shared.start(me); Typing.shared.start(me) }; Avatars.shared.start() }
        .onDisappear { Presence.shared.stop(); Typing.shared.stop(); Avatars.shared.stop() }
    }

    /// The bar steps aside for the keyboard, and inside a conversation with
    /// a customer, which is drawn full height with its composer at the foot.
    private var showsBar: Bool {
        if keyboard.visible { return false }
        switch router.tab {
        case .inbox: return router.inboxPath.isEmpty
        case .personal: return router.personalPath.isEmpty
        default: return true
        }
    }

    private var items: [ParagonTabBar.Item] {
        // The late waiting conversations on the Inbox tab and the app icon;
        // Team's unread on its own tab (founder, 2026-11-11). No Alerts tab.
        let late = inbox.badge
        return [
            .init(tab: .inbox, title: "Inbox", symbol: "tray", badge: late > 0 ? count(late) : nil),
            // Team (founder, 2026-11-11): the count, and the icon warm with a glint until read.
            .init(tab: .team, title: "Team", symbol: "bubble.left.and.bubble.right",
                  badge: team.badge > 0 ? count(team.badge) : (team.mentioned ? "@" : nil),
                  warm: team.badge > 0 || team.mentioned),
            .init(tab: .settings, title: "Settings", symbol: "gearshape", badge: nil),
        ]
    }

    private func count(_ n: Int) -> String { n > 99 ? "99+" : "\(n)" }
}
