import SwiftUI

struct LoginView: View {
    private enum Field { case email, password }
    var onUseAnotherAccount: (() -> Void)?
    @EnvironmentObject private var session: JobBridgeSessionStore
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.colorSchemeContrast) private var contrast
    @FocusState private var focused: Field?
    @State private var email = ""
    @State private var password = ""
    @State private var submitting = false
    @State private var errorMessage: String?

    private var trimmedEmail: String { email.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(spacing: 0) {
            EntryHeader(login: true).padding(.top, onUseAnotherAccount == nil ? 14 : 0)
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    if onUseAnotherAccount == nil {
                        EntryTitle(line: "Willkommen", accent: "zurück.", size: 37)
                    } else {
                        Text("Erneut einloggen")
                            .font(EntryStyle.font(32, .bold, relativeTo: .largeTitle))
                            .accessibilityAddTraits(.isHeader)
                        Text("Deine Sitzung ist abgelaufen. Melde dich an, um fortzufahren.")
                            .foregroundStyle(.secondary)
                    }
                    credentials
                    if let errorMessage {
                        Text(errorMessage)
                            .font(EntryStyle.font(15))
                            .foregroundStyle(.red)
                            .accessibilityIdentifier("login.error")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 22)
                .padding(.bottom, 12)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollDismissesKeyboard(.interactively)
            actions
        }
        .padding(.horizontal, 22)
        .frame(maxWidth: 536)
        .entryScreen()
        .tint(JobBridgeTheme.accent)
        .interactiveDismissDisabled(submitting)
        .onChange(of: email) { errorMessage = nil }
        .onChange(of: password) { errorMessage = nil }
        .onChange(of: errorMessage) { _, message in
            if let message { AccessibilityNotification.Announcement(message).post() }
        }
        .task(id: submitting) {
            guard submitting else { return }
            defer { submitting = false }
            do {
                try await session.signIn(email: trimmedEmail, password: password)
            } catch {
                guard !Task.isCancelled else { return }
                errorMessage = JobBridgeSessionStore.loginMessage(for: error)
            }
        }
    }

    private var credentials: some View {
        VStack(spacing: 0) {
            TextField("E-Mail-Adresse", text: $email,
                      prompt: Text("E-Mail-Adresse").foregroundStyle(EntryStyle.hint))
                .textContentType(.username)
                #if os(iOS) || os(visionOS)
                .keyboardType(.emailAddress)
                #endif
                .submitLabel(.next)
                .focused($focused, equals: .email)
                .onSubmit { focused = .password }
                .accessibilityIdentifier("login.email")
                .padding(.vertical, 16)
                .frame(minHeight: 60)
            Divider()
            SecureField("Passwort", text: $password,
                        prompt: Text("Passwort").foregroundStyle(EntryStyle.hint))
                .textContentType(.password)
                .submitLabel(.go)
                .focused($focused, equals: .password)
                .onSubmit(submit)
                .privacySensitive()
                .accessibilityIdentifier("login.password")
                .padding(.vertical, 16)
                .frame(minHeight: 60)
        }
        .textFieldStyle(.plain)
        .autocorrectionDisabled()
        #if os(iOS) || os(visionOS)
        .textInputAutocapitalization(.never)
        #endif
        .font(EntryStyle.font(17))
        .padding(.horizontal, 18)
        .background(Color.primary.opacity(0.055), in: .rect(cornerRadius: 20))
        .overlay {
            if contrast == .increased {
                RoundedRectangle(cornerRadius: 20).strokeBorder(Color.primary.opacity(0.7)).allowsHitTesting(false)
            }
        }
        .disabled(submitting)
    }

    private var actions: some View {
        VStack(spacing: 7) {
            Button(action: submit) {
                EntryButtonLabel(title: "Einloggen", loading: submitting)
            }
            .entryPrimary()
            .accessibilityLabel(submitting ? "Anmeldung läuft" : "Einloggen")
            .accessibilityIdentifier("login.submit")

            if let onUseAnotherAccount {
                Button("Anderes Konto verwenden", action: onUseAnotherAccount).entryLink()
            } else {
                EntryWebLink(destination: JobBridgeWeb.registration) {
                    HStack(spacing: 6) {
                        if !type.isAccessibilitySize {
                            Text("Noch kein Konto?").foregroundStyle(.secondary)
                        }
                        Text("Konto erstellen").foregroundStyle(JobBridgeTheme.accent)
                    }
                    .font(EntryStyle.font(15, .medium, relativeTo: .subheadline))
                    .frame(maxWidth: .infinity, minHeight: 44).contentShape(.rect)
                }.buttonStyle(.plain)
            }
        }
        .padding(.top, 8)
        .padding(.bottom, 8)
        .disabled(submitting)
    }

    private func submit() {
        guard !submitting else { return }
        let parts = trimmedEmail.split(separator: "@", omittingEmptySubsequences: false)
        guard parts.count == 2, parts.allSatisfy({ !$0.isEmpty }), !trimmedEmail.contains(where: \.isWhitespace) else {
            errorMessage = "Gib eine vollständige E-Mail-Adresse ein."
            focused = .email
            return
        }
        guard !password.isEmpty else {
            errorMessage = "Gib dein Passwort ein."
            focused = .password
            return
        }
        errorMessage = nil
        focused = nil
        submitting = true
    }
}
