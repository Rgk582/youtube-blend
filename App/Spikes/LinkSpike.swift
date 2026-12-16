import SwiftUI

/// Phase 3 link test (PLAN-CHANGE-1 rule A7): how YouTube links open on a real iPhone.
struct LinkSpike: View {
    static let ids = ["M7lc1UVf-VE", "aqz-KE-bpKQ", "jNQXAC9IVRw", "dQw4w9WgXcQ", "9bZkp7q19f0", "kJQP7kiw5Fk",
                      "JGwWNGJdvx8", "OPf0YbXqDm0", "RgKAFK5djSk", "fJ9rUzIMcZQ", "hT_nvWreIhg", "CevxZvSJLk8",
                      "YQHsXMglC9A", "09R8_2nJtjg", "lp-EO5I60KA", "e-ORhEE9VVg", "pRpeEdMmmQ0", "nfWlot6h_JM",
                      "7wtfhZwyrcc", "60ItHLz5WEA", "YqeW9_5kURI", "kXYiU_JCYtU", "uelHwf8o7_U", "hLQl3WQQoQ0",
                      "QK8mJJJvaes", "2Vv-BfVoq4g", "ru0K8uYEZWw", "kffacxfA7G4", "pXRviuL6vMY", "KQ6zr6kCPj8"]
    @State private var log = [SpikeLog.stamp("log started")]

    var body: some View {
        List {
            Section {
                Button("Open one video") { open("https://www.youtube.com/watch?v=M7lc1UVf-VE") }
                Button("Play 3 as a playlist") { open(playlist(3)) }
                Button("Play 30 as a playlist") { open(playlist(30)) }
                Button("Open one video (youtube:// scheme)") { open("youtube://watch?v=M7lc1UVf-VE", checkFirst: true) }
            }
            Section("Log") { SpikeLog(lines: log, id: "link-log") }
        }
        .navigationTitle("YouTube link test")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func playlist(_ n: Int) -> String {
        "https://www.youtube.com/watch_videos?video_ids=" + Self.ids.prefix(n).joined(separator: ",")
    }

    private func open(_ s: String, checkFirst: Bool = false) {
        let url = URL(string: s)!
        log.append(SpikeLog.stamp("open \(s) (length \(s.count))"))
        if checkFirst { log.append(SpikeLog.stamp("canOpenURL: \(UIApplication.shared.canOpenURL(url))")) }
        UIApplication.shared.open(url, options: [:]) { ok in log.append(SpikeLog.stamp("open result: \(ok)")) }
    }
}
