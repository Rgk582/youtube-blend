import BlendCore
import SwiftUI

struct FriendInvites: View {
    @Environment(AppModel.self) private var model
    @Environment(\.gutter) private var pad
    @State private var showing = false
    @State private var ending = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            visitors
            Button {
                showing = true
            } label: {
                Label("Invite Friends", systemImage: "qrcode")
            }.buttonStyle(ActionStyle(primary: model.members.count == 1))
            if let message = model.inviteMessage { Text(message).foregroundStyle(Color.quiet) }
        }
        .sheet(isPresented: $showing) {
            NavigationStack {
                ScrollView {
                    VStack(spacing: 18) {
                        if let url = model.inviteURL {
                            Text("Scan to join").font(.largeTitle.bold())
                            Text("Anyone with this link can join for up to 4 hours. Keep Blend open while friends join.")
                                .foregroundStyle(Color.quiet)
                            InvitationCode(url: url, joined: model.visitors.count, purpose: "Scan to join Blend")
                                .padding(.horizontal, -pad)
                            ShareLink(item: url) {
                                HStack { Image(systemName: "square.and.arrow.up"); Text("Share Link") }
                            }.buttonStyle(ActionStyle())
                            Text("Friends can choose interests without an account. Keep the invitation tab open for voting.")
                                .foregroundStyle(Color.quiet)
                            if model.visitors.isEmpty { Text("Waiting for friends…") }
                            visitors
                            Button("End Invitations", role: .destructive) { ending = true }
                                .frame(minHeight: 44)
                        } else if model.inviting {
                            Waiting("Creating invitation…")
                        } else {
                            Button("Create Invitation") { Task { await model.invite() } }.buttonStyle(ActionStyle())
                        }
                        if let message = model.inviteMessage { Text(message) }
                    }.multilineTextAlignment(.center).padding(pad)
                }.page("Invite Friends").toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { showing = false } }
                }
                .confirmationDialog("Remove all invited friends and close this link?", isPresented: $ending,
                                    titleVisibility: .visible) {
                    Button("End Invitations", role: .destructive) {
                        showing = false
                        Task { await model.endInvites() }
                    }
                }
            }.task { await model.invite() }
        }
    }

    private var visitors: some View {
        ForEach(model.visitors, id: \.id) { guest in
            HStack {
                VStack(alignment: .leading) {
                    Text(guest.displayName).font(.title2.weight(.medium))
                    Text("Joined by link").font(.subheadline).foregroundStyle(Color.quiet)
                }
                Spacer()
                Button("Remove", role: .destructive) {
                    Task { await model.refreshInvites(removing: guest.id) }
                }.accessibilityLabel("Remove \(guest.displayName)").frame(minHeight: 44)
            }
        }
    }
}
