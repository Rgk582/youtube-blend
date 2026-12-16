import BlendCore
import SwiftUI
import UniformTypeIdentifiers

struct GeminiScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.gutter) private var pad
    @State private var copied = false
    @State private var request: Task<Void, Never>?
    @State private var problem: String?
    let prompt: String
    let added: (Int) -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Text("Find More with Gemini").font(.largeTitle.bold())
                    if model.geminiPrompt != prompt {
                        Text("These picks changed. Close this sheet and start again.")
                    } else {
                        Text("Ask Gemini for videos beyond the channels you already follow.")
                        Text("The prompt includes each person’s channels and topics under a letter, plus video IDs to skip. Friends may recognize each other’s interests. Check with everyone before pasting it into Gemini.")
                            .foregroundStyle(Color.quiet)
                        DisclosureGroup("Preview prompt") {
                            Text(prompt).font(.callout).padding(.top, 12)
                        }
                        Button(copied ? "Copy Again" : "Copy Prompt") {
                            UIPasteboard.general.setItems([[UTType.utf8PlainText.identifier: prompt]],
                                options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(600)])
                            copied = true
                        }.buttonStyle(ActionStyle(primary: true)).accessibilityIdentifier("copyGemini")
                        Text("Paste the prompt into Gemini. Copy its reply, then come back here.")
                        if request != nil {
                            ProgressView("Checking videos with YouTube…")
                        } else {
                            PasteButton(payloadType: String.self) { strings in
                                guard let reply = strings.first else { return }
                                check(reply)
                            }.buttonBorderShape(.capsule).controlSize(.large)
                        }
                        if let problem { Text(problem).foregroundStyle(Color.quiet) }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(pad)
            }.page("Gemini").toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }.onDisappear { request?.cancel() }
    }

    private func check(_ reply: String) {
        guard request == nil else { return }
        problem = nil
        request = Task {
            defer { request = nil }
            do {
                let count = try await model.importGemini(reply, prompt: prompt)
                added(count)
                dismiss()
            } catch AppModel.ImportError.invalid {
                problem = "Copy the reply with one YouTube link and its matching letters per line."
            } catch AppModel.ImportError.noNewVideos {
                problem = "No new playable videos. Ask Gemini for different links."
            } catch AppModel.ImportError.changed {
                problem = "Close this sheet and copy a new prompt."
            } catch {
                problem = "Couldn’t check the links with YouTube. Try pasting again later."
            }
        }
    }
}
