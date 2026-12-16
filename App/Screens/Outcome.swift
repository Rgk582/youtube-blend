import BlendCore
import SwiftUI

extension VoteResult {
    var sentence: String {
        guard let tie = tiebreak else { return "" }
        if let face = tie.face { return "The coin landed on \(face.rawValue)." }
        if let roll = tie.roll { return "The die landed on \(roll)." }
        return ""
    }
}

struct VoteOutcome: View {
    let vote: VoteSessionController
    let result: VoteResult
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(Navigation.self) private var nav
    @State private var faceVisible = false
    @State private var turned = false
    @State private var failed = false
    @ScaledMetric(relativeTo: .title2) private var size = 88.0
    var body: some View {
        if let tie = result.tiebreak, vote.winnerStatus == .drawing, !reduce, nav.showDraw {
            draw(tie)
        } else {
            let winner = result.winner
            Text("Winner").heading()
            if !result.sentence.isEmpty { Text(result.sentence) }
            Text("Videos from YouTube").foregroundStyle(Color.quiet)
            VideoLabel(title: winner.title, channel: winner.channel, thumb: winner.thumb)
            if failed { Text("Couldn’t open YouTube. Try again.").foregroundStyle(Color.alert) }
            Button("Open in YouTube") {
                Task { failed = !(await vote.openWinner().value) }
            }.buttonStyle(ActionStyle()).disabled(vote.winnerStatus != .confirmed)
            if let totals = result.totals, !totals.isEmpty {
                SectionTitle("Final Scores")
                ForEach(totals, id: \.id) { score in
                    VStack {
                        AdaptivePair {
                            Text(title(score.id))
                        } right: {
                            Text(score.total.formatted()).monospacedDigit()
                        }
                        Divider()
                    }
                }
            }
        }
    }
    private func title(_ id: String) -> String { vote.items.first { $0.id == id }?.title ?? "Untitled" }
    private func draw(_ tie: VoteTiebreak) -> some View {
        let coin = tie.kind == .coin
        let labels = coin ? ["Heads", "Tails"] : ["1 or 2", "3 or 4", "5 or 6"]
        let shape = RoundedRectangle(cornerRadius: coin ? size / 2 : 16)
        return VStack(spacing: 24) {
            Text(coin ? "Coin Flip" : "Dice Roll").heading()
            ForEach(Array(tie.options.indices.prefix(labels.count)), id: \.self) { i in
                AdaptivePair {
                    Text(labels[i]).bold()
                } right: {
                    Text(title(tie.options[i]))
                }
            }
            Text(faceVisible ? (tie.face?.rawValue.capitalized ?? tie.roll?.description ?? "") : "")
                .font(.title2.weight(.semibold)).frame(width: size, height: size)
                .background(shape.fill(Color.sheet)).overlay(shape.strokeBorder(Color.quiet))
                .rotation3DEffect(.degrees(turned ? 360 : 0), axis: (x: 0, y: coin ? 1 : 0, z: coin ? 0 : 1))
                .accessibilityHidden(true)
        }.frame(maxWidth: .infinity)
            .task {
                withAnimation(.easeOut(duration: 0.7)) { turned = true }
                do {
                    try await Task.sleep(for: .milliseconds(700))
                    faceVisible = true
                    try await Task.sleep(for: .milliseconds(200))
                    nav.showDraw = false
                } catch {}
            }
    }
}
