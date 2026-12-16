import BlendCore
import SwiftUI

struct NameForm: View {
    @Binding var draft: String
    var rename = false
    var submit: () -> Void
    private var empty: Bool { draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    var body: some View {
        Form {
            Section {
                TextField("Name", text: $draft).accessibilityIdentifier("nameField")
                    .textInputAutocapitalization(.words).autocorrectionDisabled()
                    .submitLabel(rename ? .done : .continue).onSubmit { if !empty { submit() } }
            } header: {
                Text("Your Name").textCase(nil).font(.body)
            } footer: {
                if !rename { Text("Everyone using this phone can see this name.").font(.body) }
            }
            .listRowBackground(Color.sheet)
            if !rename {
                Button("Continue", action: submit).buttonStyle(ActionStyle()).disabled(empty)
                    .listRowBackground(Color.clear).listRowInsets(EdgeInsets())
            }
        }.page(rename ? "Rename" : "Add Person")
            .toolbar {
                if rename {
                    ToolbarItem(placement: .confirmationAction) { Button("Save", action: submit).disabled(empty) }
                }
            }
    }
}

struct SignInFailure {
    let heading, message, action: String
    init(_ error: Error, name: String) {
        (heading, message, action) =
            switch error as? PeopleError {
            case .auth(.cancelled): ("Sign-In Canceled", "You didn’t finish signing in.", "Try Again")
            case .noChannel, .api(.noChannel):
                (
                    "No YouTube Channel", "This Google Account has no YouTube channel. Choose another account.",
                    "Choose Account"
                )
            case .channelMismatch:
                (
                    "Different Channel", "Choose the Google Account you used for \(name). Nothing changed.",
                    "Choose Account"
                )
            case .auth(.network), .api(.network):
                ("You’re Offline", "Check your connection and try again.", "Try Again")
            case .auth(.invalidGrant), .api(.unauthorized):
                ("Sign In Again", "Google no longer accepts this sign-in.", "Sign In")
            case .api(.quotaExceeded):
                ("Daily Limit Reached", "Blend has reached its YouTube request limit. Try again tomorrow.", "Done")
            case .api: ("Couldn’t Load Your Videos", "YouTube didn’t return your data. Try again later.", "Try Again")
            default: ("Couldn’t Sign In", "Blend couldn’t finish signing in with Google.", "Try Again")
            }
    }
}

@MainActor @Observable private final class DuplicatePrompt {
    var name = ""
    var visible = false
    private var answer: CheckedContinuation<Bool, Never>?
    func confirm(_ person: AccountRecord, model: AppModel) async -> Bool {
        guard !Task.isCancelled else { return false }
        return await withCheckedContinuation {
            answer = $0
            name = model.name(person)
            visible = true
        }
    }
    func finish(_ update: Bool) {
        answer?.resume(returning: update)
        answer = nil
    }
}

struct SignInSheet: View {
    var person: AccountRecord?
    var verify = false
    var completed: (String) -> Void = { _ in }
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.gutter) private var pad
    @State private var draft = ""
    @State private var consent = false
    @State private var prompt = DuplicatePrompt()
    @State private var task: Task<Void, Never>?
    @State private var success: String?
    @State private var failure: SignInFailure?
    private var name: String { person.map { model.name($0) } ?? draft.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var saving: Bool { model.signInStep == .makingSummary && !prompt.visible }
    var body: some View {
        @Bindable var prompt = prompt
        NavigationStack {
            Group {
                if person != nil {
                    content
                } else {
                    NameForm(draft: $draft) { consent = true }
                        .navigationDestination(isPresented: $consent) { content.toolbar { cancel } }
                }
            }.toolbar { cancel }
        }
        .interactiveDismissDisabled(saving)
        .onAppear { if verify { begin() } }
        .onDisappear { cancelWork() }
        .alert("Update \(prompt.name)?", isPresented: $prompt.visible) {
            Button("Update") { prompt.finish(true) }
            Button("Cancel", role: .cancel) {
                cancelWork()
                dismiss()
            }
        } message: {
            Text(
                "This channel already belongs to \(prompt.name) on this phone. Keep their name and settings and update their taste summary?"
            )
        }
    }
    @ToolbarContentBuilder private var cancel: some ToolbarContent {
        if success == nil {
            ToolbarItem(placement: person == nil && !consent ? .cancellationAction : .topBarTrailing) {
                Button("Cancel") {
                    cancelWork()
                    dismiss()
                }.keyboardShortcut(.cancelAction)
            }
        }
    }
    private var content: some View {
        let reviewing = task == nil && success == nil && failure == nil && !verify
        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let success {
                    Text("\(success) is ready.").heading()
                    Text("You can pass the phone back now.")
                    Button("Done") { dismiss() }.buttonStyle(ActionStyle())
                } else if let failure {
                    Text(failure.heading).font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
                    Text(failure.message).foregroundStyle(Color.alert)
                    Button(failure.action) {
                        if failure.action == "Done" { dismiss() } else if verify { begin() } else { self.failure = nil }
                    }.buttonStyle(ActionStyle())
                } else if reviewing {
                    Text("\(name), before you sign in").heading()
                    ForEach(Policies.consent, id: \.self) { line in
                        Text(verbatim: paragraph(line))
                    }
                    PolicyLinks()
                    Button("Agree and Continue") { begin() }.buttonStyle(ActionStyle())
                } else {
                    Waiting(
                        verify
                            ? "Checking your account…"
                            : model.signInStep == .makingSummary ? "Making your taste summary…" : "Waiting for Google…"
                    ).padding(.top, 80)
                }
            }.padding(.horizontal, pad).padding(.vertical, 24)
        }.page(reviewing ? "Your Data" : person == nil ? "Add Person" : "Person")
            .navigationBarBackButtonHidden(!reviewing)
            .announceChanges(failure?.heading ?? success.map { "\($0) is ready." })
    }
    private func paragraph(_ line: String) -> String {
        guard let person else { return line }
        let on = person.channel != nil && person.preferences.showName
        return line.replacingOccurrences(
            of: "Your name is on for picks unless you turn it off.",
            with: "Your name is currently \(on ? "on" : "off") for picks.")
    }
    private func cancelWork() {
        task?.cancel()
        prompt.finish(false)
    }
    private func begin() {
        guard task == nil else { return }
        failure = nil
        task = Task { [model, prompt] in
            defer { task = nil }
            do {
                if let person {
                    if verify {
                        try await model.setShowName(true, for: person.id)
                    } else {
                        _ = try await model.reconnect(person.id)
                    }
                    guard !Task.isCancelled else { return }
                    completed(verify ? "Your name can appear on picks." : "\(name) is ready.")
                    dismiss()
                } else {
                    let added = try await model.add(name: name) { record in await prompt.confirm(record, model: model) }
                    if !Task.isCancelled { success = model.name(added) }
                }
            } catch {
                if !Task.isCancelled { failure = SignInFailure(error, name: name) }
            }
        }
    }
}
