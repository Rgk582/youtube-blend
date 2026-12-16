import BlendCore
import SwiftUI

struct PicksScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(Navigation.self) private var nav
    @Environment(\.gutter) private var pad
    @Environment(\.inFlow) private var flow
    @Environment(\.scenePhase) private var phase
    @State private var cache = BandCache()
    #if DEBUG
        @State private var bandStats = ""
    #endif
    private struct Prompt: Identifiable {
        let id = UUID()
        let text: String
    }
    @State private var prompt: Prompt?
    @State private var imported = 0
    @State private var disclosure = false
    @AccessibilityFocusState private var focused: String?
    private var current: String? { model.playsOneAtATime ? model.nextPick?.id : nil }
    var body: some View {
        let positions = Dictionary(uniqueKeysWithValues: model.people.enumerated().map { ($1.id, $0) })
        let _ = cache.resetIfNeeded(
            ids: model.people.map(\.id), permissions: model.people.map { $0.preferences.showName })
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if model.vote.notice != nil { VoteNotice() }
                    if model.picksFollowGroupChange {
                        Text("The group changed. Blend updated the picks.").onAppear {
                            AccessibilityNotification.Announcement("The group changed. Blend updated the picks.").post()
                        }
                    }
                    if flow && current == nil { bulk }
                    if !model.vote.returnable {
                        Button("Find More with Gemini") {
                            if let text = model.geminiPrompt { prompt = Prompt(text: text) }
                        }.buttonStyle(ActionStyle(primary: false)).accessibilityIdentifier("gemini")
                        if imported > 0 {
                            Text(imported == 1 ? "Added 1 video." : "Added \(imported) videos.")
                        }
                    }
                    Text("Videos from YouTube").foregroundStyle(Color.quiet)
                    LazyVStack(alignment: .leading, spacing: 32) {
                        ForEach(model.picks) { item in
                            VStack(spacing: 8) {
                                PickRow(item: item, positions: positions, cache: cache, focus: $focused)
                                if flow && current == item.id { bulk }
                            }.id(item.id)
                        }
                    }
                }.padding(.horizontal, pad).padding(.vertical, 16)
            }
            #if DEBUG
                .onScrollPhaseChange { _, phase in
                    if phase == .idle && UserDefaults.standard.bool(forKey: "seed-check-cache") {
                        bandStats = "picks=\(model.picks.count) renders=\(cache.renders)"
                    }
                }
            #endif
            .onChange(of: phase) { _, new in
                if new == .active, let current {
                    proxy.scrollTo(current, anchor: .top)
                    focused = current
                }
            }.onChange(of: current) { _, new in
                if phase == .active, let new {
                    proxy.scrollTo(new, anchor: .top)
                    focused = new
                }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !flow { bulk.padding(.horizontal, pad).padding(.vertical, 12).background(Color.room) }
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(model.vote.returnable ? "View Voting" : "Start Voting") {
                    if model.vote.returnable { nav.path.append(.voting) } else { disclosure = true }
                }.accessibilityIdentifier("voteToolbar")
                    #if DEBUG
                        .accessibilityValue(bandStats)
                    #endif
            }
        }
        .sheet(item: $prompt) { value in
            GeminiScreen(prompt: value.text) { imported = $0 }
        }
        .sheet(isPresented: $disclosure) {
            NavigationStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        Text(
                            "Blend sends each video ID, title, channel name, thumbnail link and the order of the picks to Blend’s voting website. Anyone with the vote link can see them."
                        )
                        Text("Only the phone’s owner sees the names voters type.")
                        Text("Blend doesn’t send your saved names or the reasons for these picks.")
                        Button("Start Voting") {
                            disclosure = false
                            Task {
                                await model.startVoting()
                                if nav.path.last == .blend { nav.path.append(.voting) }
                            }
                        }.buttonStyle(ActionStyle(primary: false)).accessibilityIdentifier("sendVote").disabled(
                            model.picks.isEmpty)
                    }.padding(.horizontal, pad).padding(.vertical, 24)
                }.page("Group Voting").toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { disclosure = false } }
                }
            }.presentationDetents([.medium, .large])
        }
    }
    @ViewBuilder private var bulk: some View {
        if model.nextPick == nil {
            Text("You’ve opened every pick.").frame(maxWidth: .infinity)
        } else {
            Button(model.playsOneAtATime ? "Open Next in YouTube" : "Play All in YouTube") {
                Task { await model.playAll() }
            }.buttonStyle(ActionStyle())
        }
    }
}

private struct PickRow: View {
    let item: QueueItem
    let positions: [UUID: Int]
    let cache: BandCache
    var focus: AccessibilityFocusState<String?>.Binding
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityDifferentiateWithoutColor) private var mono
    private var reason: Text {
        var text = AttributedString()
        for part in item.reason {
            var span = AttributedString(part.text)
            if !mono, let id = part.person, let slot = positions[id] { span.foregroundColor = Color.slot(slot) }
            text.append(span)
        }
        return Text(text)
    }
    var body: some View {
        let v = item.video
        let opened = model.opened.contains(item.id)
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 0) {
                reason.font(.title3.weight(.semibold)).padding(.bottom, 6)
                PickBand(slots: item.named.compactMap { positions[$0] }, cache: cache)
                VideoLabel(title: v.title, channel: v.channelTitle, thumb: v.thumbnailURL)
                if opened { Text("Opened").foregroundStyle(Color.quiet).padding(.top, 4) }
            }.accessibilityElement(children: .ignore)
                .accessibilityLabel(
                    "Why this pick. \(item.explanation). \(v.title). \(v.channelTitle)\(opened ? ". Opened" : "")"
                )
                .accessibilityFocused(focus, equals: item.id)
            if model.failedToOpen == item.id { Text("Couldn’t open YouTube. Try again.").foregroundStyle(Color.alert) }
            Button("Open in YouTube") { Task { await model.open(item.id) } }
                .buttonStyle(ActionStyle(primary: false)).accessibilityLabel("Open in YouTube, \(v.title)")
                .accessibilityIdentifier(item.id == model.picks.last?.id ? "lastPick" : "openPick")
        }
    }
}

struct VideoLabel: View {
    let title, channel: String
    let thumb: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let thumb, let url = URL(string: thumb) {
                AsyncImage(url: url) { phase in
                    if case .failure = phase {
                        EmptyView()
                    } else {
                        Color.clear.aspectRatio(16.0 / 9, contentMode: .fit)
                            .overlay { phase.image?.resizable().scaledToFit() }
                            .padding(.bottom, 8)
                    }
                }.accessibilityHidden(true)
            }
            SectionTitle(title)
            Text(channel).foregroundStyle(Color.quiet)
        }
    }
}
