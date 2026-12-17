import BlendCore
import CoreImage.CIFilterBuiltins
import SwiftUI

struct InvitationCode: View {
    let url: URL
    let joined: Int
    var purpose = "Scan to vote"
    @Environment(\.displayScale) private var scale
    @State private var code: CGImage?
    @State private var failed = false
    var body: some View {
        Group {
            if failed {
                Text("Use Share Link instead.")
            } else {
                GeometryReader { g in
                    if let code {
                        let modules = CGFloat(code.width + 8)
                        let unit = floor(min(220, g.size.width) * scale / modules) / scale
                        let side = unit * modules
                        let gap = max(0, (g.size.width - side) / 2 - 12)
                        let slots = joined == 0 ? [-1, -1] : joined == 1 ? [3] : [3, 4]
                        ZStack {
                            HStack(spacing: 0) {
                                Weave(layout: .invitation, slots: slots).frame(width: gap)
                                Spacer(minLength: 0)
                                Weave(layout: .invitation, slots: slots).frame(width: gap).rotationEffect(.degrees(180))
                            }
                            Image(decorative: code, scale: 1).interpolation(.none).resizable()
                                .frame(width: unit * CGFloat(code.width), height: unit * CGFloat(code.height))
                                .padding(4 * unit).background(Color.white)
                        }.frame(width: g.size.width, height: g.size.height)
                    }
                }.frame(height: 220).accessibilityElement(children: .ignore).accessibilityLabel(Text(purpose))
            }
        }.task(id: url) {
            let filter = CIFilter.qrCodeGenerator()
            filter.message = Data(url.absoluteString.utf8)
            filter.correctionLevel = "M"
            if let image = filter.outputImage { code = CIContext().createCGImage(image, from: image.extent) }
            failed = code == nil
        }
    }
}

struct Invitation: View {
    let url: URL
    let joined: Int
    @Environment(\.openURL) private var openURL
    @Environment(\.gutter) private var pad
    @Environment(\.dynamicTypeSize) private var type
    @State private var failed = false
    var body: some View {
        VStack(spacing: 12) {
            Text("Scan to vote.").accessibilityHidden(true)
            InvitationCode(url: url, joined: joined).padding(.horizontal, -pad)
            Text(verbatim: url.absoluteString).textSelection(.enabled).multilineTextAlignment(.center)
            ViewThatFits(in: .horizontal) {
                if !type.isAccessibilitySize {
                    HStack(spacing: 8) {
                        share.fixedSize()
                        local.fixedSize()
                    }
                }
                VStack(spacing: 8) {
                    share
                    local
                }
            }
            if failed { Text("Couldn’t open Safari. Share the link instead.").foregroundStyle(Color.alert) }
        }
    }
    private var share: some View {
        ShareLink(item: url) {
            HStack(spacing: 6) {
                Image(systemName: "square.and.arrow.up").accessibilityHidden(true)
                Text("Share Link")
            }
        }.buttonStyle(ActionStyle(primary: false))
    }
    private var local: some View {
        Button("Vote on This Phone") { openURL(url) { failed = !$0 } }.buttonStyle(ActionStyle(primary: false))
    }
}

struct VoterList: View {
    let vote: VoteSessionController
    @Environment(\.accessibilityDifferentiateWithoutColor) private var mono
    var body: some View {
        let counts = vote.counts
        let status = "\(counts.finished) of \(counts.joined) finished"
        AdaptivePair {
            SectionTitle("Voters")
        } right: {
            Text(status).monospacedDigit().foregroundStyle(Color.quiet)
        }
        .announceChanges(status)
        if vote.voters.isEmpty { Text("Waiting for voters.") }
        ForEach(vote.voters.indices, id: \.self) { index in
            let voter = vote.voters[index]
            HStack(spacing: 12) {
                Rectangle().fill(mono ? Color.quiet : .slot(3 + index)).frame(width: 26, height: 3).accessibilityHidden(
                    true)
                AdaptivePair {
                    SectionTitle(voter.name)
                } right: {
                    Text(voter.finished ? "Finished" : "In progress").foregroundStyle(Color.quiet)
                }
            }.frame(minHeight: 52).accessibilityElement(children: .combine)
        }
    }
}
