import SwiftUI

/// Settings → Atlas → Conversations: the desktop's Atlas tab Conversations (owner, 2026-12-02: "a way to go in and turn
/// off any conversations it's handling ... bulk options like quickly turning on/off or changing the agent a group is
/// assigned to"). `paragon_atlas_conversations` lists them; pick one or many, then Turn off / Turn on / Change mission
/// (`paragon_atlas_conversations_set`, each one through `paragon_thread_atlas_set`). Only Atlas control may act;
/// everyone else who reaches it reads. Tapping a name opens the conversation.
struct AtlasConversations: Decodable {
    struct MissionRef: Decodable, Hashable { let id: String; let name: String }
    struct MissionOpt: Decodable, Hashable, Identifiable { let id: String; let name: String; let kind: String? }
    struct Row: Decodable, Identifiable, Hashable {
        let threadId: String
        let personId: String
        let name: String
        let state: String
        let mission: MissionRef?
        let brand: String?
        let lastAt: String?
        let lastDir: String?
        let lastBody: String?
        let messages: Int?
        var id: String { threadId }
    }
    let canControl: Bool
    let missions: [MissionOpt]
    let rows: [Row]
}
struct AtlasBulkResult: Decodable { let ok: Int }

extension API {
    static func atlasConversations() async throws -> AtlasConversations {
        try await rpc("paragon_atlas_conversations", as: AtlasConversations.self)
    }
    @discardableResult
    static func atlasConversationsSet(_ threads: [String], action: String, mission: String? = nil) async throws -> AtlasBulkResult {
        try await rpc("paragon_atlas_conversations_set", ["p_threads": threads, "p_action": action, "p_mission": mission], as: AtlasBulkResult.self)
    }
}

struct AtlasConversationsView: View {
    @State private var data: AtlasConversations?
    @State private var error: String?
    @State private var show = "running"
    @State private var picked: Set<String> = []
    @State private var busy = false
    @State private var confirm: (action: String, mission: AtlasConversations.MissionOpt?)?

    private let filters: [(String, String)] = [("running", "Running"), ("handed_off", "Handed off"), ("paused", "Off"), ("all", "All")]
    private var rows: [AtlasConversations.Row] {
        (data?.rows ?? []).filter { show == "all" || $0.state == show }
    }

    var body: some View {
        List {
            Section {
                Picker("Show", selection: $show) {
                    ForEach(filters, id: \.0) { f in Text(f.1).tag(f.0) }
                }
                .pickerStyle(.segmented)
            }
            .listRowBackground(Theme.bg)
            if let e = error {
                Section { Text(e).font(.meta).foregroundStyle(Theme.rose) }.listRowBackground(Theme.card)
            }
            if data?.canControl == true && !picked.isEmpty {
                Section {
                    HStack(spacing: 10) {
                        Text("\(picked.count) picked").font(.uiMedium).foregroundStyle(Theme.text)
                        Spacer()
                        Button("Turn off") { ask("interrupt") }.foregroundStyle(Theme.rose)
                        Button("Turn on") { ask("resume") }.foregroundStyle(Theme.teal)
                        Menu("Mission") {
                            ForEach(data?.missions ?? []) { m in Button(AtlasMissionBar.missionName(m.name)) { ask("mission", m) } }
                        }
                        .foregroundStyle(Theme.violet)
                    }
                    .buttonStyle(.plain).font(.ui).disabled(busy)
                }
                .listRowBackground(Theme.card)
            }
            Section(label: "\(rows.count) conversations") {
                if data?.canControl == true && !rows.isEmpty {
                    Button(picked.isSuperset(of: rows.map(\.id)) ? "Unpick all" : "Pick all \(rows.count)") {
                        if picked.isSuperset(of: rows.map(\.id)) { picked.subtract(rows.map(\.id)) } else { picked.formUnion(rows.map(\.id)) }
                    }
                    .font(.meta).foregroundStyle(Theme.violet)
                }
                ForEach(rows) { r in row(r) }
                if data != nil && rows.isEmpty {
                    Text("Nothing here.").font(.meta).foregroundStyle(Theme.muted)
                }
            }
            .listRowBackground(Theme.card)
        }
        .scrollContentBackground(.hidden)
        .background(Theme.bg)
        .navigationTitle("Atlas conversations")
        .task { await load() }
        .refreshable { await load() }
        .confirmationDialog(confirmTitle, isPresented: Binding(get: { confirm != nil }, set: { if !$0 { confirm = nil } }), titleVisibility: .visible) {
            Button(confirmButton) { if let c = confirm { Task { await run(c.action, c.mission) } } }
            Button("Cancel", role: .cancel) { confirm = nil }
        }
    }

    private func row(_ r: AtlasConversations.Row) -> some View {
        HStack(spacing: 12) {
            if data?.canControl == true {
                Button {
                    if picked.contains(r.id) { picked.remove(r.id) } else { picked.insert(r.id) }
                } label: {
                    Image(systemName: picked.contains(r.id) ? "checkmark.square.fill" : "square")
                        .foregroundStyle(picked.contains(r.id) ? Theme.violet : Theme.muted)
                }
                .buttonStyle(.plain)
            }
            Button { Router.shared.open(.person(personId: r.personId, threadId: r.threadId)) } label: {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(r.name).font(.uiMedium).foregroundStyle(Theme.text).lineLimit(1)
                        Text(stateLabel(r.state)).font(.meta).foregroundStyle(stateColor(r.state))
                    }
                    Text([r.mission.map { AtlasMissionBar.missionName($0.name) }, r.brand].compactMap { $0 }.joined(separator: " · "))
                        .font(.meta).foregroundStyle(Theme.secondary).lineLimit(1)
                    if let b = r.lastBody, !b.isEmpty {
                        Text((r.lastDir == "inbound" ? "They: " : "Atlas: ") + b).font(.meta).foregroundStyle(Theme.muted).lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    private func stateLabel(_ s: String) -> String {
        switch s {
        case "running": return "Running"
        case "handed_off": return "Handed off"
        case "paused": return "Off"
        default: return "Done"
        }
    }
    private func stateColor(_ s: String) -> Color {
        switch s {
        case "running": return Theme.violet
        case "handed_off": return Theme.amber
        default: return Theme.muted
        }
    }
    private var confirmTitle: String {
        guard let c = confirm else { return "" }
        switch c.action {
        case "interrupt": return "Turn Atlas off on \(picked.count) conversations?"
        case "resume": return "Turn Atlas back on for \(picked.count) conversations?"
        default: return "Move \(picked.count) conversations to \(c.mission.map { AtlasMissionBar.missionName($0.name) } ?? "this mission")?"
        }
    }
    private var confirmButton: String {
        switch confirm?.action {
        case "interrupt": return "Turn off"
        case "resume": return "Turn on"
        default: return "Move them"
        }
    }

    private func ask(_ action: String, _ m: AtlasConversations.MissionOpt? = nil) {
        if picked.count == 1 { Task { await run(action, m) } } else { confirm = (action, m) }
    }

    private func run(_ action: String, _ m: AtlasConversations.MissionOpt?) async {
        confirm = nil
        busy = true; defer { busy = false }
        do {
            let r = try await API.atlasConversationsSet(Array(picked), action: action, mission: m?.id)
            Toast.shared.show(action == "interrupt" ? "Atlas off on \(r.ok)" : action == "resume" ? "Atlas on for \(r.ok)" : "Moved \(r.ok)")
            picked = []
            await load()
        } catch { self.error = error.localizedDescription }
    }

    private func load() async {
        do { data = try await API.atlasConversations(); error = nil } catch { self.error = error.localizedDescription }
    }
}
