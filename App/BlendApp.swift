import BlendCore
import SwiftUI

@main
struct BlendApp: App {
    @State private var model: AppModel
    @Environment(\.scenePhase) private var scenePhase
    #if DEBUG
    private static let seed = Seed(.standard)
    #endif

    init() {
        let model = Self.makeModel()
        _model = State(initialValue: model)
        BackgroundRefresh.start(model.store)
    }

    var body: some Scene {
        WindowGroup {
            SpikesView()  // temporary: phase 3 spikes
                .environment(model)
                .task {
                    #if DEBUG
                    await Self.seed?.addPeople(to: model)
                    #endif
                    await model.start()
                }
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active: model.setActive(true)
            case .background: model.setActive(false)
            default: break  // Inactive also means Control Center or Google's sign-in sheet.
            }
        }
    }

    private static func makeModel() -> AppModel {
        #if DEBUG
        if let seed { return seed.makeModel() }
        #endif
        return AppModel(auth: GoogleAuthService(), api: YouTubeClient(), secrets: KeychainStore(), voteService: VoteClient(),
                        directory: .applicationSupportDirectory.appending(path: "people"),
                        region: Locale.current.region?.identifier ?? "US",
                        openURL: { await UIApplication.shared.open($0) })
    }
}
