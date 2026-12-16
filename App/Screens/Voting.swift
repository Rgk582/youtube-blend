import BlendCore
import SwiftUI

extension VoteSessionController {
    var returnable: Bool {
        phase != .idle && phase != .ended || failedRequest == .endVoting || pendingRequest == .endVoting
    }
    var notice: String? {
        if pendingRequest == .endVoting { return "Ending voting…" }
        if let failedRequest {
            switch failedRequest {
            case .start: return "Couldn’t start voting."
            case .closeRound: return "Couldn’t close the round."
            case .sendPicks: return "Couldn’t send fresh picks."
            case .endVoting: return "Couldn’t end voting."
            }
        }
        if let connectionProblem {
            switch connectionProblem {
            case .offline: return "You’re offline. Reconnecting…"
            case .server: return "Couldn’t update voting. Reconnecting…"
            case .rateLimited: return "Too many requests. Retrying…"
            }
        }
        if endReason == .groupChanged { return "Voting ended because the group changed" }
        if endReason == .expired { return "This vote has ended" }
        if winnerStatus == .checking { return "Checking the winner…" }
        if winnerStatus == .unverified { return "Blend couldn’t verify the winner." }
        if closeRefused { return "Nobody has answered yet. Wait for an answer or end voting." }
        return nil
    }
}

struct VoteNotice: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        let vote = model.vote
        if let notice = vote.notice {
            VStack(alignment: .leading, spacing: 8) {
                if vote.pendingRequest == .endVoting || vote.winnerStatus == .checking && vote.connectionProblem == nil
                {
                    Waiting(notice)
                } else {
                    Text(notice).foregroundStyle(vote.connectionProblem == .rateLimited ? Color.quiet : .alert)
                }
                if vote.failedRequest != nil {
                    Button("Try Again") { vote.retry() }.buttonStyle(ActionStyle(primary: false))
                }
            }.padding(.vertical, 8)
        }
    }
}

struct VotingScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(Navigation.self) private var nav
    @Environment(\.gutter) private var pad
    @Environment(\.inFlow) private var flow
    @Environment(\.dismiss) private var dismiss
    @State private var end = false
    @State private var close = false
    private var vote: VoteSessionController { model.vote }
    private var rating: Bool { vote.phase == .rating }
    private var round: String { rating ? "Rating Round" : "Swipe Round" }
    private var active: Bool { rating || vote.phase == .swipe }
    var body: some View {
        List {
            Group {
                if vote.notice != nil { VoteNotice() }
                switch vote.phase {
                case .starting: Waiting("Starting voting…")
                case .swipe, .rating: ballot
                case .needsCandidates:
                    if vote.failedRequest == nil {
                        let n = vote.freshPickCount
                        Waiting(
                            n == 0
                                ? "Checking for more picks…"
                                : n == 1 ? "Getting one fresh pick…" : "Getting \(n) fresh picks…")
                    }
                case .result:
                    if let result = vote.result { VoteOutcome(vote: vote, result: result) }
                case .noPick:
                    Text("No pick this time").heading()
                    Text("Nobody voted yes.")
                    back
                case .ended:
                    if vote.failedRequest == nil && vote.pendingRequest == nil {
                        if vote.endReason == .host { Text("Voting has ended").heading() }
                        back
                    }
                case .idle: EmptyView()
                }
                if flow || !active { actions }
            }.listRowInsets(EdgeInsets(top: 6, leading: pad, bottom: 6, trailing: pad)).listRowSeparator(.hidden)
                .listRowBackground(Color.room)
        }.listStyle(.plain).page("Voting")
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if active && !flow { actions.padding(.horizontal, pad).background(Color.room) }
            }
            .alert("Close \(round)?", isPresented: $close) {
                Button("Cancel", role: .cancel) {}
                Button("Close \(round)") { vote.closeRound() }
            } message: {
                Text(
                    rating
                        ? "Some voters haven’t finished. Each missing rating counts as 5."
                        : "Some voters haven’t finished. Only answers already in will count.")
            }
            .alert("End Voting?", isPresented: $end) {
                Button("Cancel", role: .cancel) {}
                Button("End Voting", role: .destructive) { vote.endVoting() }
            } message: {
                Text("Everyone will lose access to this vote.")
            }
            .onChange(of: vote.phase) { _, _ in close = false }
            .announceChanges(active ? round : vote.phase == .noPick ? "No pick this time. Nobody voted yes." : nil)
    }
    @ViewBuilder private var ballot: some View {
        Text(round).heading().multilineTextAlignment(.center).frame(maxWidth: .infinity)
        if !rating && vote.candidateSet == 2 {
            let n = vote.items.count
            Text(n == 1 ? "Nobody voted yes. Here’s one fresh pick." : "Nobody voted yes. Here are \(n) fresh picks.")
        }
        if let url = vote.linkURL { Invitation(url: url, joined: vote.counts.joined) }
        VoterList(vote: vote)
        if rating { Text("Missing ratings count as 5.").foregroundStyle(Color.quiet) }
    }
    private var actions: some View {
        VStack(spacing: 8) {
            if active {
                if vote.pendingRequest == .closeRound {
                    Waiting("Closing round…")
                } else {
                    Button("Close \(round)") {
                        let counts = vote.counts
                        if counts.finished < counts.joined && (rating || counts.answered > 0) {
                            close = true
                        } else {
                            vote.closeRound()
                        }
                    }.buttonStyle(ActionStyle()).disabled(!vote.canCloseRound)
                }
            }
            if vote.phase != .idle && vote.phase != .ended {
                Button("End Voting", role: .destructive) { end = true }.danger()
            }
        }.padding(.vertical, 8)
    }
    private var back: some View {
        let group = vote.endReason == .groupChanged || !nav.path.contains(.blend)
        return Button(group ? "Back to Group" : "Back to Picks") {
            if group { nav.home() } else { dismiss() }
        }.buttonStyle(ActionStyle())
    }
}
