import BlendCore
import SwiftUI

struct PersonScreen: View {
    enum Sheet: String, Identifiable {
        case rename, reconnect, verify, forget
        var id: String { rawValue }
    }
    @Environment(AppModel.self) private var model
    @Environment(Navigation.self) private var nav
    @Environment(\.accessibilityDifferentiateWithoutColor) private var mono
    @Environment(\.dynamicTypeSize) private var type
    @ScaledMetric(relativeTo: .largeTitle) private var size = 41.0
    let id: UUID
    @State private var sheet: Sheet?
    @State private var draft = ""
    @State private var authorize = false
    @State private var reset = false
    @State private var message: String?
    @State private var turningOff = false
    private var person: AccountRecord? { model.people.first { $0.id == id } }
    var body: some View {
        Form {
            if model.vote.notice != nil { VoteNotice().listRowBackground(Color.room) }
            if let p = person {
                let name = model.name(p)
                let index = model.people.firstIndex { $0.id == id } ?? 0
                Section {
                    VStack(alignment: .leading, spacing: 4) {
                        AdaptivePair {
                            Text(name).font(.system(size: size, weight: .medium)).foregroundStyle(
                                p.state != .ready ? Color.quiet : mono ? .ink : .slot(index))
                        } right: {
                            Button("Rename") {
                                draft = p.label
                                sheet = .rename
                            }.buttonStyle(.plain).frame(minHeight: 44)
                        }
                        Text(p.status).foregroundStyle(Color.quiet)
                        Text(p.detail)
                        if p.typedName.isEmpty && p.channel != nil { Text("Channel from YouTube") }
                        if p.state == .temporarilyUnavailable {
                            Button("Try Again") { Task { await model.maintain() } }.buttonStyle(
                                ActionStyle(primary: false))
                        }
                        if let message { Text(message).padding(.top, 12) }
                    }
                }.listRowBackground(Color.room)
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        let title = "Show My Name on Picks"
                        if type.isAccessibilitySize { Text(title).accessibilityHidden(true) }
                        Toggle(
                            isOn: Binding(
                                get: { p.preferences.showName && !turningOff },
                                set: { on in
                                    if on { authorize = true } else { hideName() }
                                })
                        ) {
                            if !type.isAccessibilitySize { Text(title) }
                        }.accessibilityLabel(title).accessibilityIdentifier("nameToggle").tint(.slot(1))
                            .disabled(turningOff || (!p.preferences.showName && p.channel == nil))
                        Text("Only you can turn this on. Anyone using this phone can turn it off.").foregroundStyle(
                            Color.quiet)
                        if !p.preferences.showName && p.channel == nil { Text("Reconnect before turning this on.") }
                    }
                }.listRowBackground(Color.room)
                Section {
                    if p.state != .refreshDue {
                        Button("Reconnect") { if p.channel == nil { reset = true } else { sheet = .reconnect } }
                            .buttonStyle(ActionStyle(primary: false))
                    }
                    Button("Forget This Person", role: .destructive) { sheet = .forget }.danger()
                }.listRowBackground(Color.room).listRowSeparator(.hidden)
            }
        }.page("Person")
            .announceChanges(message)
            .alert("Show Your Name on Picks?", isPresented: $authorize) {
                Button("Sign In") { sheet = .verify }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(
                    "Sign in as \(person.map { model.name($0) } ?? "") to let Blend show your name with a channel or topic."
                )
            }
            .alert("Start Over?", isPresented: $reset) {
                Button("Start Over", role: .destructive) { sheet = .reconnect }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(
                    "Blend can’t verify the previous channel. Starting over clears the saved sign-in and settings. Your name will be off for picks."
                )
            }
            .sheet(item: $sheet) { choice in
                switch choice {
                case .rename:
                    NavigationStack {
                        NameForm(draft: $draft, rename: true) {
                            Task {
                                await model.rename(id, to: draft.trimmingCharacters(in: .whitespacesAndNewlines))
                                message = nil
                                sheet = nil
                            }
                        }.toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { sheet = nil } } }
                    }
                case .reconnect, .verify:
                    if let person { SignInSheet(person: person, verify: choice == .verify) { message = $0 } }
                case .forget: RemovalSheet(id: id)
                }
            }
            .onChange(of: person == nil) { _, gone in if gone && sheet != .forget { nav.home() } }
    }
    private func hideName() {
        turningOff = true
        message = nil
        Task {
            defer { turningOff = false }
            do { try await model.setShowName(false, for: id) } catch {
                message = "Blend couldn’t save this change. Try again."
            }
        }
    }
}

struct RemovalSheet: View {
    var id: UUID?
    @Environment(AppModel.self) private var model
    @Environment(Navigation.self) private var nav
    @Environment(\.dismiss) private var dismiss
    @Environment(\.gutter) private var pad
    @State private var busy = false
    @State private var failed = false
    var body: some View {
        let name = model.people.first { $0.id == id }.map { model.name($0) } ?? ""
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if busy {
                    Waiting("Removing data…")
                } else {
                    Text(id == nil ? "Delete All Data?" : "Forget \(name)?").heading()
                    Text(
                        id == nil
                            ? "Remove everyone’s sign-ins and taste summaries from this iPhone and ask Google to remove Blend’s access for everyone? This can’t be undone."
                            : "Remove \(name)’s sign-in and taste summary from this iPhone and ask Google to remove Blend’s access? This can’t be undone."
                    )
                    if failed { Text("Couldn’t remove data. Try again.").foregroundStyle(Color.alert) }
                    Button(id == nil ? "Delete All Data" : "Forget This Person", role: .destructive) { remove() }
                        .danger().accessibilityIdentifier("confirmRemoval")
                    Button("Cancel") { dismiss() }.buttonStyle(ActionStyle(primary: false)).keyboardShortcut(
                        .cancelAction)
                }
            }.padding(.horizontal, pad).padding(.vertical, 32)
        }.background(Color.room).foregroundStyle(Color.ink).interactiveDismissDisabled(busy)
            .presentationDetents([.medium, .large])
    }
    private func remove() {
        busy = true
        Task {
            if let id { await model.forget(id) } else { await model.deleteAll() }
            if model.people.contains(where: { id == nil || $0.id == id }) {
                busy = false
                failed = true
            } else {
                dismiss()
                nav.home()
            }
        }
    }
}

struct RemovalMessage: View {
    @Environment(AppModel.self) private var model
    let notice: AppModel.RemovalNotice
    private var message: String {
        switch notice {
        case .removed: "Removed from this phone."
        case .pending: "Removed from this phone. Access removal at Google is pending"
        case .removeManually: "Removed from this phone. Remove Blend’s access in your Google Account."
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(message)
            if notice != .removed { PermissionLink() }
            Button("Done") { model.dismissRemovalNotice() }.frame(minHeight: 44)
        }.onChange(of: message, initial: true) { _, value in AccessibilityNotification.Announcement(value).post() }
    }
}
