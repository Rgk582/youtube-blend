import BlendCore
import SwiftUI

struct BlendScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(Navigation.self) private var nav
    @Environment(\.gutter) private var pad
    @State private var reachedPicks = false
    private var picks: Bool { model.buildState == .idle && !model.picks.isEmpty }
    var body: some View {
        Group {
            switch model.buildState {
            case .running(let step):
                if reachedPicks && model.picks.isEmpty { Waiting("Updating picks…") } else { Building(step: step) }
            case .idle: if picks { PicksScreen() }
            case .needsMembers: recovery(model.readiness, "", retry: false)
            case .empty: recovery("No Videos Found", "Blend couldn’t find any videos for this group.", add: true)
            case .failed(.network): recovery("You’re Offline", "Check your connection and try again.")
            case .failed(.quota):
                recovery(
                    "Daily Limit Reached", "Blend has reached its YouTube request limit. Try again tomorrow.",
                    retry: false)
            case .failed(.other):
                recovery(
                    "Couldn’t Build the Blend", "Blend couldn’t load videos from YouTube. Try again later.", back: true)
            }
        }.page(picks || reachedPicks ? "Picks" : "Building the Blend")
            .onChange(of: model.buildState, initial: true) { _, state in
                if picks { reachedPicks = true }
                if state == .needsMembers && !reachedPicks && nav.path.last == .blend { nav.home() }
            }
            .onDisappear { if !nav.path.contains(.blend) && !reachedPicks { model.cancelBuild() } }
    }
    private func recovery(
        _ heading: String, _ detail: String, retry: Bool = true, add: Bool = false, back: Bool = false
    ) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VoteNotice()
                Text(heading).font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
                if !detail.isEmpty { Text(detail).foregroundStyle(add ? Color.ink : .alert) }
                if retry { Button("Try Again") { model.build() }.buttonStyle(ActionStyle()) }
                if add {
                    Button("Add Person", systemImage: "plus") { nav.home(add: true) }.buttonStyle(
                        ActionStyle(primary: false))
                }
                if !retry || back { Button("Back to Group") { nav.home() }.buttonStyle(ActionStyle(primary: !retry)) }
            }.padding(.horizontal, pad).padding(.vertical, 24)
        }.onAppear { AccessibilityNotification.Announcement(heading).post() }
    }
}

private struct Building: View {
    let step: AppModel.BuildStep
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.scenePhase) private var phase
    @Environment(\.gutter) private var pad
    @State private var start: Date?
    @State private var elapsed: TimeInterval = 0
    private var message: String {
        switch step {
        case .updatingSummaries: "Updating taste summaries…"
        case .findingVideos: "Finding recent videos…"
        case .choosing: "Choosing videos for the group…"
        }
    }
    var body: some View {
        let slots = model.slots + model.visitors.indices.map { model.people.count + $0 }
        GeometryReader { g in
            ScrollView {
                VStack(spacing: 46) {
                    if slots.count >= 2 {
                        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: start == nil)) { tick in
                            let t = start.map { elapsed + tick.date.timeIntervalSince($0) } ?? elapsed
                            Weave(layout: .loom(reduce ? 0 : t), slots: slots)
                        }.frame(height: 236)
                    }
                    Text(message).font(.title2.weight(.semibold)).multilineTextAlignment(.center).padding(
                        .horizontal, pad)
                }.frame(maxWidth: .infinity, minHeight: g.size.height)
            }
        }.onChange(of: phase == .active && !reduce, initial: true) { _, running in
            if running {
                start = .now
            } else if let start {
                elapsed += Date.now.timeIntervalSince(start)
                self.start = nil
            }
        }.onChange(of: message, initial: true) { _, text in AccessibilityNotification.Announcement(text).post() }
    }
}
