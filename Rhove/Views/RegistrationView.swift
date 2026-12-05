import SwiftUI

struct WelcomeView: View {
    @EnvironmentObject var store: AppStore
    var onRegister: () -> Void
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    RhoveWordmark(logoSize: 56).padding(.top, 24)
                    ZStack(alignment: .bottomLeading) {
                        BundledPhoto(name: "ridge")
                        LinearGradient(colors: [.clear, .black.opacity(0.65)], startPoint: .top, endPoint: .bottom)
                        Text("Your next chapter\nstarts outside.").font(.largeTitle.bold())
                            .foregroundStyle(.white).padding(24)
                    }.frame(height: 280).clipShape(RoundedRectangle(cornerRadius: 28))
                    Text("Find your trail.\nFind your people.").font(.largeTitle.bold())
                    Text("Discover inspiring outings, learn what fits you, and make room for the next adventure.")
                        .foregroundStyle(.secondary)
                    if let notice = store.authNotice {
                        Label(notice, systemImage: "clock.badge.exclamationmark").font(.subheadline.weight(.semibold))
                            .foregroundStyle(RhoveTheme.clay).accessibilityIdentifier("welcome.authNotice")
                    }
                    NavigationLink {
                        RegistrationView(onRegister: onRegister)
                    } label: {
                        HStack { Text(store.isCloud ? "Sign Up" : "Create Profile").bold(); Spacer(); Image(systemName: "arrow.right") }
                            .padding().foregroundStyle(RhoveTheme.pine).background(RhoveTheme.copper, in: RoundedRectangle(cornerRadius: 18))
                    }
                    if store.isCloud {
                        NavigationLink {
                            LoginView()
                        } label: {
                            HStack { Text("Log In").bold(); Spacer(); Image(systemName: "person.crop.circle") }
                                .padding().background(.white, in: RoundedRectangle(cornerRadius: 18))
                        }
                        Text("Your account and saved trails are stored securely with Rhove's account service. Sample scenery is illustrative.")
                            .font(.caption).foregroundStyle(.secondary)
                    } else {
                        if !store.profiles.isEmpty {
                            Menu("Continue a local demo profile") {
                                ForEach(store.profiles) { p in Button(p.name + " (@" + p.username + ")") { store.useProfile(p.id) } }
                            }
                        }
                        Text("LOCAL DEMO · Profiles stay on this device. No online account is created. Sample scenery is illustrative.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }.padding(24)
            }.background(RhoveTheme.cream).foregroundStyle(RhoveTheme.forest)
        }
    }
}

struct RegistrationView: View {
    private enum Field: Hashable { case name, username, email, password, confirmation }
    @EnvironmentObject var store: AppStore
    var onRegister: () -> Void
    @State private var name = ""
    @State private var username = ""
    @State private var email = ""
    @State private var password = ""
    @State private var confirmation = ""
    @State private var errors: [String: String] = [:]
    @State private var busy = false
    @State private var confirmationSent = false
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focusedField: Field?
    var body: some View {
        Form {
            Section {
                Text("Let's get you outdoors.").font(.title.bold()).foregroundStyle(RhoveTheme.forest)
                Text(store.isCloud ? "Create your Rhove account, then tell us what you're looking for."
                                   : "Create your demo profile, then tell us what you're looking for.").foregroundStyle(.secondary)
            }.listRowBackground(Color.clear)
            Section("Your profile") {
                TextField("Name", text: $name).textContentType(.name)
                    .focused($focusedField, equals: .name).submitLabel(.next)
                    .onSubmit { focusedField = .username }
                    .accessibilityIdentifier("registration.name")
                error("name")
                TextField(store.isCloud ? "Username" : "Requested username", text: $username).textInputAutocapitalization(.never)
                    .autocorrectionDisabled().accessibilityIdentifier("registration.username")
                    .focused($focusedField, equals: .username).submitLabel(.next)
                    .onSubmit { focusedField = .email }
                error("username")
                TextField("Email", text: $email).keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .textContentType(.emailAddress)
                    .focused($focusedField, equals: .email).submitLabel(.next)
                    .onSubmit { focusedField = .password }
                    .accessibilityIdentifier("registration.email")
                error("email")
            }
            Section {
                SecureField("Password", text: $password)
                    // Cloud accounts use a real password (.newPassword lets iOS suggest and save one).
                    // The local demo discards the value, so it is treated as a disposable secret.
                    .textContentType(store.isCloud ? .newPassword : .oneTimeCode)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .focused($focusedField, equals: .password).submitLabel(.next)
                    .onSubmit { focusedField = .confirmation }
                    .accessibilityIdentifier("registration.password")
                error("password")
                SecureField("Confirm password", text: $confirmation)
                    .textContentType(store.isCloud ? .newPassword : .oneTimeCode)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .focused($focusedField, equals: .confirmation).submitLabel(.done)
                    .onSubmit { focusedField = nil }
                    .accessibilityIdentifier("registration.confirmation")
                error("confirmation")
            } header: { Text(store.isCloud ? "Password" : "Demo credentials") } footer: {
                Text(store.isCloud
                     ? "At least 8 characters, a number, and a symbol. Your password is sent securely to Rhove's account service and is never stored on this phone."
                     : "Use a dummy password: 8+ characters, a number, and a symbol. It is validated, then discarded—not saved or used to authenticate. Username checks cover this device and reserved test names only.")
            }
            if let message = errors["form"] {
                Section { Text(message).foregroundStyle(.red).accessibilityIdentifier("registration.error") }
            }
            Section {
                PrimaryButton(title: busy ? "Creating Account…" : (store.isCloud ? "Create Account" : "Create Profile")) { create() }
                    .disabled(busy)  // TC-F1-12: a double tap cannot create two accounts
                    .accessibilityIdentifier("registration.create")
            }.listRowBackground(Color.clear)
        }.scrollContentBackground(.hidden).background(RhoveTheme.cream)
            .scrollDismissesKeyboard(.interactively)
            .alert("Check your email", isPresented: $confirmationSent) {
                Button("OK") { dismiss() }
            } message: {
                Text("We sent a link to confirm your account. Open it on any device, then come back and log in.")
            }
            .navigationTitle(store.isCloud ? "Sign Up" : "Create Profile").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { focusedField = nil }
                        .accessibilityIdentifier("registration.dismissKeyboard")
                }
            }
    }

    private func create() {
        guard !busy else { return }
        focusedField = nil
        errors = RegistrationValidation.errors(name: name, username: username, email: email, password: password,
            confirmation: confirmation, profiles: store.isCloud ? [] : store.profiles)
        guard errors.isEmpty else { return }
        guard store.isCloud else {
            if store.register(name: name, username: username, email: email) { password = ""; confirmation = ""; onRegister() }
            return
        }
        busy = true
        Task {
            let message = await store.signUp(name: name, username: username, email: email, password: password)
            busy = false
            guard let message else { password = ""; confirmation = ""; onRegister(); return }
            if message == BackendError.confirmationRequired.userMessage {
                password = ""; confirmation = ""; confirmationSent = true; return
            }
            let lower = message.lowercased()
            let field = lower.contains("username") ? "username" : lower.contains("email") ? "email"
                : lower.contains("password") ? "password" : "form"
            errors = [field: message]
        }
    }

    @ViewBuilder private func error(_ field: String) -> some View {
        if let message = errors[field] { Text(message).font(.caption).foregroundStyle(.red) }
    }
}

/// FR002 / TC-F1-06, TC-F1-07, TC-F12-04: sign in with email and password.
struct LoginView: View {
    @EnvironmentObject var store: AppStore
    @State private var email = ""
    @State private var password = ""
    @State private var message: String?
    @State private var busy = false

    var body: some View {
        Form {
            Section {
                Text("Welcome back.").font(.title.bold()).foregroundStyle(RhoveTheme.forest)
            }.listRowBackground(Color.clear)
            Section {
                TextField("Email", text: $email).keyboardType(.emailAddress).textContentType(.username)
                    .textInputAutocapitalization(.never).autocorrectionDisabled().accessibilityIdentifier("login.email")
                SecureField("Password", text: $password).textContentType(.password).accessibilityIdentifier("login.password")
            }
            if let message {
                Section { Text(message).foregroundStyle(.red).accessibilityIdentifier("login.error") }
            }
            Section {
                PrimaryButton(title: busy ? "Logging In…" : "Log In") { logIn() }
                    .disabled(busy).accessibilityIdentifier("login.submit")
                NavigationLink("Forgot password?") { ForgotPasswordView(email: email) }
                    .accessibilityIdentifier("login.forgot")
            }.listRowBackground(Color.clear)
        }.scrollContentBackground(.hidden).background(RhoveTheme.cream)
            .navigationTitle("Log In").navigationBarTitleDisplayMode(.inline)
    }

    private func logIn() {
        guard !busy else { return }
        let address = email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard address.range(of: "^[A-Z0-9._%+-]+@[A-Z0-9.-]+\\.[A-Z]{2,}$", options: [.regularExpression, .caseInsensitive]) != nil else {
            message = "Enter a valid email address."; return
        }
        guard !password.isEmpty else { message = "Enter your password."; return }
        busy = true
        Task {
            message = await store.signIn(email: address, password: password)
            busy = false
            if message == nil { password = "" }
        }
    }
}
