import BlendCore
import SwiftUI

enum Policies {
    static let consent = [
        "Blend uses YouTube API Services to read your channel name and ID, liked videos, subscriptions and playlists, including the videos in them. Blend can’t change your account.",
        "Blend uses this information to make a taste summary and pick videos for the group. It never shows your lists to anyone.",
        "Your Google sign-in stays in this iPhone’s Keychain. Blend keeps your sign-in and taste summary on this phone until you remove them. It refreshes the summary and stops using it after 30 days if it can’t refresh it.",
        "The owner of this phone can include you in a blend with any group on this phone, even when you’re away.",
        "A pick can say why it fits the group and show your name next to a channel or topic. Your name is on for picks unless you turn it off. You can change Show My Name on Picks by tapping your name.",
        "When the phone's owner starts a group vote, the videos picked for the group (video ID, title, channel name, thumbnail link and their order) are sent to Blend's voting website, where anyone with the vote link can see them. Nothing else about you is sent.",
        "With everyone’s permission, Find More with Gemini sends combined group topics and public video details through Blend’s server to Google Gemini. YouTube receives the search terms. Blend leaves out names, sign-ins and individual lists.",
        "Only the phone’s owner sees the names voters type.",
        "To remove your data, tap your name and choose Forget This Person. You can also remove Blend’s access in your Google Account.",
        "Google may warn you that it hasn’t verified Blend.",
        "By tapping Agree and Continue, you agree to this use of your data and the YouTube Terms of Service.",
    ]
    static let voting = [
        "When you start a vote, Blend sends video titles, channel names, thumbnail links, video IDs and the order of the picks to vote.ryanhq.me. Anyone with the vote link can see them. Your Google account data and the reasons for your picks stay off the site.",
        "The site keeps the names voters type, their answers and ratings, the session code, access keys, timestamps and any tie result. Only the phone’s owner sees the names voters type. Each voter sees only their own answers and the final scores.",
        "You can’t open a vote once 24 hours have passed since it started. Its data is deleted then, and if that fails the server tries again every hour. Removing someone from the group ends voting. Each voter’s browser saves a key so they can return. It clears the key when it learns the vote has ended or when the page next loads after expiry.",
        "Cloudflare hosts the site. Blend keeps no request logs or IP addresses. See the Blend Privacy Policy for details about Cloudflare’s logs.",
    ]
}

struct PermissionLink: View {
    var body: some View {
        Link(destination: URL(string: "https://myaccount.google.com/permissions")!) {
            Text("Google Account Permissions").underline().frame(minHeight: 44)
        }
    }
}

struct PolicyLinks: View {
    var settings = false
    var body: some View {
        if settings { privacy }
        link("YouTube Terms of Service", "https://www.youtube.com/t/terms")
        link("Google Privacy Policy", "https://policies.google.com/privacy")
        if !settings { privacy }
    }
    private var privacy: some View {
        link("Blend Privacy Policy", "https://rgk582.github.io/youtube-blend/privacy.html")
    }
    private func link(_ title: String, _ url: String) -> some View {
        Link(destination: URL(string: url)!) {
            Text(title).underline().frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        }
    }
}

struct SettingsScreen: View {
    @Environment(AppModel.self) private var model
    @State private var deleting = false
    var body: some View {
        Form {
            if model.vote.notice != nil { VoteNotice().listRowBackground(Color.room) }
            Text("To cast to a TV, use the YouTube app.").listRowBackground(Color.room)
            Section("Group Voting") {
                VStack(alignment: .leading, spacing: 16) { ForEach(Policies.voting, id: \.self) { Text($0) } }
            }.listRowBackground(Color.sheet)
            Section("Privacy and Terms") { PolicyLinks(settings: true) }.listRowBackground(Color.sheet)
            Section("Remove Access at Google") {
                Text(
                    "Open Google Account Permissions, choose Blend and remove its access. To delete your data from this phone, tap your name in Blend and choose Forget This Person."
                )
                PermissionLink()
            }.listRowBackground(Color.sheet)
            if !model.people.isEmpty {
                Button("Delete All Data", role: .destructive) { deleting = true }.danger().listRowBackground(Color.room)
            }
            Text("Videos from YouTube").foregroundStyle(Color.quiet).listRowBackground(Color.room)
        }.textCase(nil).page("Settings").sheet(isPresented: $deleting) { RemovalSheet() }
    }
}
