import SwiftUI

@main
struct ParagonApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @Environment(\.scenePhase) private var phase

    init() {
        // The desktop's chrome rail colour under the tabs and the titles.
        let tab = UITabBarAppearance()
        tab.configureWithOpaqueBackground()
        tab.backgroundColor = UIColor(Theme.panel)
        tab.shadowColor = UIColor(Theme.border)
        UITabBar.appearance().standardAppearance = tab
        UITabBar.appearance().scrollEdgeAppearance = tab
        let nav = UINavigationBarAppearance()
        nav.configureWithOpaqueBackground()
        nav.backgroundColor = UIColor(Theme.bg)
        nav.shadowColor = UIColor(Theme.border)
        nav.titleTextAttributes = [.foregroundColor: UIColor(Theme.text), .font: Figtree.uiFont(17, .semibold)]
        nav.largeTitleTextAttributes = [.foregroundColor: UIColor(Theme.text), .font: Figtree.uiFont(32, .bold)]
        UINavigationBar.appearance().standardAppearance = nav
        UINavigationBar.appearance().scrollEdgeAppearance = nav
        UINavigationBar.appearance().compactAppearance = nav
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(Session.shared)
                .environment(Router.shared)
                .environment(CallManager.shared)
                .environment(Presence.shared)
                .environment(TeamStore.shared)
                // Anything that names no font of its own (menus, buttons, forms).
                .font(.fig(17))
                .preferredColorScheme(.dark)
                .tint(Theme.cyan)
        }
        .onChange(of: phase) { _, now in
            if now == .active {
                Task { await Session.shared.wake() }
                PushManager.shared.refreshBadge()
                Presence.shared.retrack()
                // The ringtone may have been changed on the desktop.
                Task { await Ringtones.sync() }
                Task { await TeamModel.shared.load() }
                // Who's on the phone, now (Build 25).
                Task { await TeamStore.shared.load() }
                // Back to the front: the inbox now (a gold card filed while away).
                InboxModel.shared.refreshSoon()
                Task { await InboxModel.shared.syncPromises() }
            }
        }
    }
}
