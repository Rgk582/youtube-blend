import SwiftUI
import WebKit

struct PlayerSpike: View {
    @StateObject private var model = PlayerModel()

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                PlayerWebView(webView: model.webView)
                    .frame(maxWidth: .infinity)
                    .aspectRatio(16 / 9, contentMode: .fit)
                HStack {
                    Button("Start") { model.start() }
                    Button("Skip to last 10 seconds") { model.skipToEnd() }
                    Button("Next") { model.next() }
                }
                .buttonStyle(.bordered)
                SpikeLog(lines: model.log, id: "player-log")
                    .padding(.horizontal)
            }
        }
        .navigationTitle("Player spike")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct PlayerWebView: UIViewRepresentable {
    let webView: WKWebView
    func makeUIView(context: Context) -> WKWebView { webView }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

@MainActor
final class PlayerModel: NSObject, ObservableObject, WKScriptMessageHandler {
    @Published var log = [SpikeLog.stamp("log started")]
    let queue = ["M7lc1UVf-VE", "aqz-KE-bpKQ", "jNQXAC9IVRw"]
    private var index = 0
    private var stopped = false
    let webView: WKWebView

    override init() {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.allowsPictureInPictureMediaPlayback = false
        config.allowsAirPlayForMediaPlayback = true
        webView = WKWebView(frame: .zero, configuration: config)
        webView.accessibilityIdentifier = "player"
        webView.scrollView.isScrollEnabled = false
        super.init()
        config.userContentController.add(self, name: "ev")
        // YouTube's Required Minimum Functionality: iOS apps identify with https://<bundle id, lowercased>.
        let origin = "https://" + (Bundle.main.bundleIdentifier ?? "").lowercased()
        webView.loadHTMLString(Self.html(origin: origin, videoId: queue[0]), baseURL: URL(string: origin))
    }

    func start() { add("tap Start"); stopped = false; js("player.playVideo()") }
    func skipToEnd() { add("tap Skip"); js("player.seekTo(Math.max(0, player.getDuration() - 10), true)") }
    func next() { add("tap Next"); stopped = false; advance() }

    private func advance() {
        guard !stopped else { return }
        // Stops at the end instead of wrapping, so errors on every video can't loop forever.
        guard index + 1 < queue.count else { add("end of queue"); stopped = true; return }
        index += 1
        add("loadVideoById \(queue[index]) (\(index + 1) of \(queue.count))")
        js("player.loadVideoById('\(queue[index])')")
    }

    private func add(_ s: String) { log.append(SpikeLog.stamp(s)) }

    private func js(_ code: String) {
        // void 0: player calls return the player object, which WebKit can't hand back to Swift.
        webView.evaluateJavaScript(code + "; void 0") { [weak self] _, error in
            if let error { self?.add("JS error: \(error.localizedDescription)") }
        }
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: String], let t = body["t"], let v = body["v"] else { return }
        switch t {
        case "state":
            let names = ["-1": "unstarted", "0": "ended", "1": "playing", "2": "paused", "3": "buffering", "5": "cued"]
            add("state \(v) \(names[v] ?? "?")")
            if v == "0" { advance() }
        case "error":
            if v == "153" {
                add("ERROR 153: Referer problem")
                stopped = true
            } else {
                add("ERROR \(v)")
                if ["2", "5", "100", "101", "150"].contains(v) { advance() }
            }
        default:
            add(v.isEmpty ? t : "\(t): \(v)")
        }
    }

    private static func html(origin: String, videoId: String) -> String {
        let o = origin.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? origin
        return """
        <!doctype html><html><head>
        <meta name="viewport" content="width=device-width,initial-scale=1">
        <meta name="referrer" content="strict-origin-when-cross-origin">
        <style>html,body{margin:0;height:100%;background:#000}iframe{position:absolute;top:0;left:0;width:100%;height:100%;border:0}</style>
        </head><body>
        <iframe id="player" src="https://www.youtube.com/embed/\(videoId)?playsinline=1&enablejsapi=1&rel=0&controls=1&origin=\(o)"
          referrerpolicy="strict-origin-when-cross-origin" allow="autoplay; encrypted-media; fullscreen" allowfullscreen></iframe>
        <script>
        function send(t, v) { webkit.messageHandlers.ev.postMessage({t: t, v: String(v)}); }
        send('page', 'referrer=' + JSON.stringify(document.referrer) + ' origin=' + location.origin + ' href=' + location.href);
        var player;
        function onYouTubeIframeAPIReady() {
          player = new YT.Player('player', { events: {
            onReady: function () { send('onReady', ''); },
            onStateChange: function (e) { send('state', e.data); },
            onError: function (e) { send('error', e.data); },
            onAutoplayBlocked: function () { send('onAutoplayBlocked', ''); }
          }});
        }
        </script>
        <script src="https://www.youtube.com/iframe_api" onerror="send('iframe_api', 'script failed to load')"></script>
        </body></html>
        """
    }
}
