import SwiftUI

/// Temporary root screen for the phase 3 spikes. Delete with the rest of App/Spikes.
struct SpikesView: View {
    var body: some View {
        NavigationStack {
            List {
                NavigationLink("Sign-in spike") { AuthSpike() }
                NavigationLink("YouTube link test") { LinkSpike() }
            }
            .navigationTitle("Spikes")
        }
    }
}

/// Plain timestamped log shared by the spikes.
struct SpikeLog: View {
    let lines: [String]
    let id: String

    var body: some View {
        Text(lines.joined(separator: "\n"))
            .font(.caption.monospaced())
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityIdentifier(id)
    }

    static func stamp(_ s: String) -> String {
        Date().formatted(.dateTime.hour().minute().second()) + " " + s
    }
}
