import BlendCore
import SwiftUI

enum Route: Hashable {
    case person(UUID)
    case settings, blend, voting
}
@MainActor @Observable final class Navigation {
    var path: [Route] = []
    var adding = false
    var showDraw = false
    func home(add: Bool = false) {
        path = []
        adding = add
    }
}

struct BlendRoot: View {
    var body: some View {
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "seed-accessibility") {
            RootContent().dynamicTypeSize(.accessibility2)
        } else {
            RootContent()
        }
        #else
        RootContent()
        #endif
    }
}

private struct RootContent: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dynamicTypeSize) private var type
    @State private var nav = Navigation()
    var body: some View {
        @Bindable var nav = nav
        GeometryReader { g in
            NavigationStack(path: $nav.path) {
                GroupScreen()
                    .navigationDestination(for: Route.self) { route in
                        switch route {
                        case .person(let id): PersonScreen(id: id)
                        case .settings: SettingsScreen()
                        case .blend: BlendScreen()
                        case .voting: VotingScreen()
                        }
                    }
            }
            .task(id: model.inviteURL) { await model.watchInvites() }
            .sheet(isPresented: $nav.adding) { SignInSheet() }
            .environment(nav)
            .environment(\.gutter, g.size.width < 375 ? 16 : 22)
            .environment(\.inFlow, type.isAccessibilitySize || g.size.height < 480)
            .tint(.ink)
            #if DEBUG
                .preferredColorScheme(UserDefaults.standard.bool(forKey: "seed-light") ? .light : nil)
            #endif
            .onChange(of: model.vote.winnerStatus) { _, status in
                nav.showDraw = status == .drawing && nav.path.last == .voting
            }
            .onChange(of: nav.path) { _, path in
                if path.last != .voting { nav.showDraw = false }
            }
            .announceChanges(model.vote.connectionProblem == .rateLimited ? nil : model.vote.notice)
            .announceChanges(
                model.vote.winnerStatus == .confirmed
                    ? model.vote.result.map { "Winner. \($0.sentence) \($0.winner.title)" } : nil)
        }
    }
}

extension AppModel {
    var slots: [Int] { people.indices.filter { i in members.contains { $0.id == people[i].id } } }
    var readiness: String { members.count == 1 ? "One more person needs to be ready." : "Two people need to be ready." }
    func name(_ p: AccountRecord) -> String {
        let name = p.label
        let prior = people.prefix { $0.id != p.id }.filter { $0.label == name }.count
        return prior == 0 ? name : "\(name) (\(prior+1))"
    }
}

extension AccountRecord {
    var label: String { displayName.isEmpty ? "Unnamed Person" : displayName }
    var status: String {
        switch state {
        case .ready: "Ready"
        case .refreshDue: "Refreshing"
        case .temporarilyUnavailable: "Temporarily unavailable"
        case .needsSignIn: "Needs sign-in"
        }
    }
    var detail: String {
        switch state {
        case .ready: "Blend can include you in this group."
        case .refreshDue: "Blend is updating your taste summary."
        case .temporarilyUnavailable: "Blend couldn’t update your taste summary. Try again when you’re online."
        case .needsSignIn: "Sign in with Google again to join the group."
        }
    }
}

private struct GroupScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(Navigation.self) private var nav
    @Environment(\.gutter) private var pad
    @Environment(\.inFlow) private var flow
    @ScaledMetric(relativeTo: .largeTitle) private var title = 45.0
    private var inlineControls: Bool { flow || (!ready && model.people.count > 2) }
    private var ready: Bool { model.members.count >= 2 }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text("Blend").font(.system(size: title, weight: .semibold)).accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("blendRoot")
                    Spacer()
                    NavigationLink(value: Route.settings) {
                        Label("Settings", systemImage: "gearshape").labelStyle(.iconOnly).font(.title2).frame(
                            width: 44, height: 44)
                    }
                }.padding(.horizontal, pad).padding(.vertical, 12)
                if !model.isLoaded {
                    Waiting("Opening Blend…")
                } else {
                    VoteNotice().padding(.horizontal, pad)
                    if let notice = model.removalNotice {
                        RemovalMessage(notice: notice).padding(.horizontal, pad).padding(.bottom, 16)
                    }
                    if model.people.isEmpty {
                        VStack(alignment: .leading, spacing: 16) {
                            Text("Who’s Watching?").heading()
                            Text(
                                "Sign in on this phone, then invite friends from theirs. Blend needs two people to pick videos."
                            )
                            add.padding(.top, 8)
                        }.padding(.horizontal, pad).padding(.top, 20)
                    } else {
                        SectionTitle("People").padding(.horizontal, pad).padding(.top, 12)
                        Roster()
                        if model.canInvite {
                            FriendInvites().padding(.horizontal, pad).padding(.top, 12)
                        }
                        add.padding(.horizontal, pad).padding(.top, 12)
                        if inlineControls { controls }
                    }
                }
            }.padding(.bottom, 16)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !inlineControls && !model.people.isEmpty && model.isLoaded { controls }
        }
        .page("Blend").toolbar(.hidden, for: .navigationBar)
    }
    private var add: some View {
        Button {
            nav.adding = true
        } label: {
            Label("Add Person", systemImage: "plus")
        }.buttonStyle(ActionStyle(primary: !model.canInvite))
    }
    private var controls: some View {
        VStack(spacing: 8) {
            if model.vote.returnable {
                NavigationLink("View Voting", value: Route.voting).buttonStyle(ActionStyle(primary: false))
            }
            if !ready {
                Text(model.readiness)
                ForEach(model.people) { p in
                    switch p.state {
                    case .ready: EmptyView()
                    case .needsSignIn: Text("\(model.name(p)) needs to sign in.")
                    case .refreshDue: Text("\(model.name(p)) is still refreshing.")
                    case .temporarilyUnavailable: Text("\(model.name(p)) is temporarily unavailable.")
                    }
                }
            } else if model.people.count + model.visitors.count > model.members.count {
                Text("Only people marked Ready take part.")
            }
            Button("Blend") {
                model.build()
                nav.path.append(.blend)
            }.buttonStyle(ActionStyle()).disabled(!ready)
        }.foregroundStyle(Color.quiet).padding(.horizontal, pad).padding(.vertical, 12).background(Color.room)
    }
}

private struct Centers: PreferenceKey {
    static let defaultValue: [UUID: Anchor<CGPoint>] = [:]
    static func reduce(value: inout [UUID: Anchor<CGPoint>], nextValue: () -> [UUID: Anchor<CGPoint>]) {
        value.merge(nextValue(), uniquingKeysWith: { $1 })
    }
}

private struct Roster: View {
    @Environment(AppModel.self) private var model
    @Environment(\.gutter) private var pad
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.accessibilityDifferentiateWithoutColor) private var mono
    @ScaledMetric(relativeTo: .largeTitle) private var large = 41.0
    @ScaledMetric(relativeTo: .title) private var small = 28.0
    @State private var width: CGFloat = 0
    @State private var settled = false
    private var compact: Bool { model.people.count >= 5 }
    var body: some View {
        let slots = model.slots
        let weave = slots.count >= 2
        let available = width * 0.48 - pad - 12
        VStack(spacing: 0) {
            ViewThatFits(in: .horizontal) {
                if weave && !type.isAccessibilitySize && available > 0 {
                    rows(side: true, slots: slots)
                        .overlayPreferenceValue(Centers.self) { anchors in
                            GeometryReader { g in
                                let centers = slots.compactMap { i in anchors[model.people[i].id].map { g[$0].y } }
                                if centers.count == slots.count {
                                    Weave(layout: .group(centers, compact), slots: slots)
                                        .frame(width: g.size.width * 0.52)
                                        .offset(x: g.size.width * 0.48, y: settled || reduce ? 0 : 8)
                                        .task(id: centers) {
                                            settled = false
                                            withAnimation(reduce ? nil : .easeOut(duration: 0.6)) { settled = true }
                                        }
                                }
                            }
                        }
                }
                VStack(spacing: 0) {
                    rows(side: false, slots: slots).padding(.trailing, pad)
                    if weave { Weave(layout: .loom(0), slots: slots).frame(height: 160) }
                }
            }
        }.frame(maxWidth: .infinity).onGeometryChange(for: CGFloat.self) {
            $0.size.width
        } action: {
            width = $0
        }
    }
    private func rows(side: Bool, slots: [Int]) -> some View {
        VStack(spacing: 0) {
            ForEach(model.people) { p in
                let index = model.people.firstIndex { $0.id == p.id } ?? 0
                let ready = slots.contains(index)
                NavigationLink(value: Route.person(p.id)) {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(model.name(p)).font(.system(size: compact ? small : large, weight: .medium))
                                .foregroundStyle(!ready ? Color.quiet : mono ? .ink : .slot(index))
                                .anchorPreference(key: Centers.self, value: .center) { [p.id: $0] }
                            HStack(spacing: 6) {
                                if p.state == .refreshDue && !reduce { ProgressView() }
                                Text(p.status)
                                if side { chevron }
                            }.foregroundStyle(Color.quiet)
                            if p.typedName.isEmpty && p.channel != nil {
                                Text("Channel from YouTube").foregroundStyle(Color.quiet)
                            }
                        }.fixedSize(horizontal: side, vertical: true)
                        Spacer(minLength: 0)
                        if !side { chevron }
                    }.padding(.trailing, side ? width * 0.52 + 12 : 0)
                        .padding(.vertical, 12).frame(
                            maxWidth: .infinity, minHeight: compact ? 82 : 110, alignment: .leading
                        ).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityElement(children: .combine).accessibilityIdentifier("person\(index)")
            }
        }.padding(.leading, pad)
    }
    private var chevron: some View {
        Image(systemName: "chevron.right").font(.footnote.bold()).foregroundStyle(Color.quiet).accessibilityHidden(true)
    }
}
