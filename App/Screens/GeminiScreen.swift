import BlendCore
import SwiftUI

struct GeminiAction: View {
    @Environment(AppModel.self) private var model
    @Environment(\.gutter) private var pad
    @State private var showing = false
    @State private var access = ""
    @State private var approved: [String] = []
    @State private var message: String?
    @State private var request: Task<Void, Never>?

    private var needsCode: Bool {
        #if DEBUG
        if UserDefaults.standard.object(forKey: "seed-people") != nil { return false }
        #endif
        return !model.hasDiscoveryAccess
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if model.discovering {
                ProgressView("Finding videos with Gemini…")
            } else {
                Button("Find More with Gemini") {
                    if approved == model.discoveryTopics && !needsCode { find() }
                    else { showing = true }
                }.buttonStyle(ActionStyle(primary: false)).accessibilityIdentifier("gemini")
            }
            if let message { Text(message).font(.callout).foregroundStyle(Color.quiet) }
        }
        .onDisappear { request?.cancel() }
        .sheet(isPresented: $showing, onDismiss: { access = "" }) {
            NavigationStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        Text("Share group topics?").font(.title.bold())
                        Text(model.discoveryTopics.joined(separator: ", ")).font(.headline)
                        Text("Blend sends these combined topics through its Cloudflare server to Google Gemini. YouTube receives the searches on a signed-in account.")
                        Text("Gemini ranks public video IDs, titles, ages and whether the group knows each channel. It gets no names, sign-ins or personal lists. Topics can still reveal interests.")
                        Text("Ask everyone first. This also applies to repeat searches for these topics until you leave Picks.")
                        if needsCode {
                            SecureField("Blend host code", text: $access)
                                .textFieldStyle(.roundedBorder).textInputAutocapitalization(.never).autocorrectionDisabled()
                            Text("Saved in Keychain on this phone. Use the host code, never a Google API key.").font(.footnote)
                        }
                        Button("Agree and Find Videos") {
                            approved = model.discoveryTopics
                            showing = false
                            find()
                        }.buttonStyle(ActionStyle()).accessibilityIdentifier("approveDiscovery")
                            .disabled(needsCode && access.isEmpty)
                    }.padding(pad)
                }.page("Gemini").toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { showing = false } }
                }
            }
        }
    }

    private func find() {
        var code = access.trimmingCharacters(in: .whitespacesAndNewlines)
        #if DEBUG
        if UserDefaults.standard.object(forKey: "seed-people") != nil { code = "seed" }
        #endif
        message = nil
        request = Task {
            do {
                let count = try await model.discover(access: code, approvedTopics: approved)
                message = count == 1 ? "Added 1 video." : "Added \(count) videos."
            } catch DiscoveryError.access {
                message = "Check the Blend host code and try again."
            } catch DiscoveryError.limit, APIError.quotaExceeded {
                message = "Search limit reached. Your picks are unchanged."
            } catch DiscoveryError.noResults {
                message = "No new videos this time. Your picks are unchanged."
            } catch {
                message = "Couldn’t find more videos. You can still use your picks."
            }
        }
    }
}
