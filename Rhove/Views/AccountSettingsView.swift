import SwiftUI

/// Profile > Account: change name, username, email or password.
struct AccountSettingsView: View {
    @EnvironmentObject var store: AppStore
    var body: some View {
        List {
            Section {
                NavigationLink { NameForm() } label: {
                    LabeledContent("Name", value: store.profile?.name ?? "")
                }.accessibilityIdentifier("account.name")
                NavigationLink { NameForm() } label: {
                    LabeledContent("Username", value: "@" + (store.profile?.username ?? ""))
                }.accessibilityIdentifier("account.username")
            }
            Section {
                NavigationLink { EmailForm() } label: {
                    LabeledContent("Email", value: store.profile?.email ?? "")
                }.accessibilityIdentifier("account.email")
                NavigationLink("Password") { PasswordForm() }.accessibilityIdentifier("account.password")
            }
        }.scrollContentBackground(.hidden).background(RhoveTheme.cream)
            .navigationTitle("Account").navigationBarTitleDisplayMode(.inline)
    }
}

/// Shared layout: fields, then an error, then a save button that ignores double taps.
private struct AccountForm<Fields: View>: View {
    let title: String
    let button: String
    var note: String?
    let problem: String?
    let busy: Bool
    let save: () -> Void
    @ViewBuilder let fields: () -> Fields
    var body: some View {
        Form {
            Section { fields() } footer: { if let note { Text(note) } }
            if let problem {
                Section { Text(problem).foregroundStyle(.red).accessibilityIdentifier("account.error") }
            }
            Section {
                PrimaryButton(title: busy ? "One moment…" : button) { if !busy { save() } }
                    .disabled(busy).accessibilityIdentifier("account.save")
            }.listRowBackground(Color.clear)
        }.scrollContentBackground(.hidden).background(RhoveTheme.cream)
            .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
    }
}

private struct NameForm: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var username = ""
    @State private var problem: String?
    @State private var busy = false
    @State private var loaded = false
    @State private var done = false
    var body: some View {
        AccountForm(title: "Name & Username", button: "Save", problem: problem, busy: busy, save: save) {
            TextField("Name", text: $name).textContentType(.name)
            TextField("Username", text: $username).textInputAutocapitalization(.never).autocorrectionDisabled()
        }
        .onAppear {
            guard !loaded else { return }
            loaded = true
            name = store.profile?.name ?? ""
            username = store.profile?.username ?? ""
        }
        .alert("Profile updated", isPresented: $done) { Button("OK") { dismiss() } }
    }
    private func save() {
        problem = name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Enter your name."
            : name.count > 100 ? "Name must be 100 characters or fewer."
            : AccountValidation.username(username, current: store.profile?.username ?? "")
        guard problem == nil else { return }
        busy = true
        Task {
            problem = await store.saveName(name, username: username)
            busy = false
            done = problem == nil
        }
    }
}

private struct EmailForm: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var email = ""
    @State private var password = ""
    @State private var problem: String?
    @State private var busy = false
    @State private var done = false
    var body: some View {
        AccountForm(title: "Change Email", button: "Send Links",
                    note: "We'll email a link to your old and new addresses. Your email changes after you open both.",
                    problem: problem, busy: busy, save: save) {
            TextField("New email", text: $email).keyboardType(.emailAddress).textContentType(.emailAddress)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
            SecureField("Current password", text: $password).textContentType(.password)
        }
        .alert("Check both inboxes", isPresented: $done) { Button("OK") { dismiss() } } message: {
            Text("Open the links we sent to your old and new addresses. Until then, keep using your old email.")
        }
    }
    private func save() {
        let clean = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        problem = clean == store.profile?.email.lowercased() ? "That's already your email address."
            : AccountValidation.email(email) ?? (password.isEmpty ? "Enter your current password." : nil)
        guard problem == nil else { return }
        busy = true
        Task {
            problem = await store.changeEmail(to: email, currentPassword: password)
            busy = false
            password = ""
            done = problem == nil
        }
    }
}

private struct PasswordForm: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var current = ""
    @State private var new = ""
    @State private var again = ""
    @State private var problem: String?
    @State private var busy = false
    @State private var done = false
    var body: some View {
        AccountForm(title: "Change Password", button: "Change Password",
                    note: "At least 8 characters, a number, and a symbol. Your other devices will be logged out.",
                    problem: problem, busy: busy, save: save) {
            SecureField("Current password", text: $current).textContentType(.password)
            SecureField("New password", text: $new).textContentType(.newPassword)
            SecureField("Confirm new password", text: $again).textContentType(.newPassword)
        }
        .alert("Password changed", isPresented: $done) { Button("OK") { dismiss() } }
    }
    private func save() {
        problem = current.isEmpty ? "Enter your current password."
            : AccountValidation.password(new) ?? AccountValidation.confirmation(again, password: new)
        guard problem == nil else { return }
        busy = true
        Task {
            problem = await store.changePassword(from: current, to: new)
            busy = false
            if problem == nil { current = ""; new = ""; again = ""; done = true }
        }
    }
}

/// Log In > Forgot password?
struct ForgotPasswordView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State var email: String
    @State private var problem: String?
    @State private var busy = false
    @State private var done = false
    var body: some View {
        AccountForm(title: "Reset Password", button: "Send Reset Link",
                    note: "Open the link on this iPhone within one hour.",
                    problem: problem, busy: busy, save: save) {
            TextField("Email", text: $email).keyboardType(.emailAddress).textContentType(.username)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
        }
        .alert("Check your email", isPresented: $done) { Button("OK") { dismiss() } } message: {
            Text("If that email has a Rhove account, we sent it a link to choose a new password.")
        }
    }
    private func save() {
        // Not AccountValidation.email: it rejects addresses that are already registered.
        let clean = email.trimmingCharacters(in: .whitespacesAndNewlines)
        let valid = clean.range(of: "^[A-Z0-9._%+-]+@[A-Z0-9.-]+\\.[A-Z]{2,}$", options: [.regularExpression, .caseInsensitive]) != nil
        problem = valid ? nil : "Enter a valid email address."
        guard valid else { return }
        busy = true
        Task {
            problem = await store.requestPasswordReset(email: clean)
            busy = false
            done = problem == nil
        }
    }
}

/// Opened by a valid reset link.
struct NewPasswordView: View {
    @EnvironmentObject var store: AppStore
    @State private var new = ""
    @State private var again = ""
    @State private var problem: String?
    @State private var busy = false
    var body: some View {
        NavigationStack {
            AccountForm(title: "Choose a New Password", button: "Save and Log In",
                        note: "At least 8 characters, a number, and a symbol. Your other devices will be logged out.",
                        problem: problem, busy: busy, save: save) {
                SecureField("New password", text: $new).textContentType(.newPassword)
                SecureField("Confirm new password", text: $again).textContentType(.newPassword)
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Cancel") { store.cancelPasswordReset() }.disabled(busy) }
            }
        }.interactiveDismissDisabled()
    }
    private func save() {
        problem = AccountValidation.password(new) ?? AccountValidation.confirmation(again, password: new)
        guard problem == nil else { return }
        busy = true
        Task {
            problem = await store.finishPasswordReset(newPassword: new)
            busy = false
        }
    }
}
