import SwiftUI

struct LoginView: View {
    private enum Field: String {
        case email = "login.email"
        case password = "login.password"

        var title: LocalizedStringKey {
            switch self {
            case .email: "E-Mail-Adresse"
            case .password: "Passwort"
            }
        }
    }

    @EnvironmentObject private var session: JobBridgeSessionStore
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.colorSchemeContrast) private var contrast
    @FocusState private var focused: Field?
    @State private var email = ""
    @State private var password = ""
    @State private var revealPassword = false
    @State private var submitting = false
    @State private var errorMessage: String?

    private var trimmedEmail: String { email.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                JobBridgePageTitle(title: "Willkommen zurück")

                VStack(alignment: .leading, spacing: 14) {
                    emailField
                    passwordField
                }
                .padding(.top, 24)
                .disabled(submitting)

                if let errorMessage {
                    Text(errorMessage)
                        .font(JobBridgeTypography.detail)
                        .foregroundStyle(.red)
                        .padding(.top, 10)
                        .accessibilityIdentifier("login.error")
                }

                Link(destination: JobBridgeWeb.passwordRecovery) {
                    Text("Passwort vergessen?")
                        .font(JobBridgeTypography.detail)
                        .multilineTextAlignment(.leading)
                        .frame(minHeight: 44, alignment: .leading)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .foregroundStyle(JobBridgeTheme.accent)
                .padding(.top, 4)
                .disabled(submitting)
                .accessibilityHint("Öffnet die Passwort-Wiederherstellung im Browser.")

            }
            .frame(maxWidth: JobBridgeTheme.columnWidth, alignment: .leading)
            .padding(.horizontal, JobBridgeTheme.pageInset)
            .padding(.top, 18)
            .padding(.bottom, 24)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollDismissesKeyboard(.interactively)
        .jobBridgeBottomBar { submitButton }
        .background(JobBridgeTheme.canvas.ignoresSafeArea())
        .jobBridgeNavigationTitle("Einloggen")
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

    private var emailField: some View {
        VStack(alignment: .leading, spacing: 8) {
            fieldLabel(.email)
            input(.email) {
                TextField("", text: $email)
                    .textContentType(.username)
                    #if os(iOS) || os(visionOS)
                    .keyboardType(.emailAddress)
                    #endif
                    .submitLabel(.next)
                    .onSubmit { focused = .password }
            }
        }
    }

    private var passwordField: some View {
        VStack(alignment: .leading, spacing: 2) {
            if typeSize >= .accessibility2 {
                fieldLabel(.password)
                passwordVisibilityButton
            } else {
                HStack(alignment: .firstTextBaseline) {
                    fieldLabel(.password)
                    Spacer(minLength: 12)
                    passwordVisibilityButton
                }
            }
            input(.password) {
                #if os(iOS) || os(visionOS)
                LoginPasswordField(text: $password, isRevealed: revealPassword,
                                   wantsFocus: focused == .password, focusChanged: { editing in
                    if editing {
                        focused = .password
                    } else if focused == .password {
                        focused = nil
                    }
                }, onSubmit: submit)
                .privacySensitive()
                #else
                Group {
                    if revealPassword {
                        TextField("", text: $password)
                    } else {
                        SecureField("", text: $password)
                    }
                }
                .textContentType(.password)
                .submitLabel(.go)
                .onSubmit(submit)
                .privacySensitive()
                #endif
            }
        }
    }

    private var passwordVisibilityButton: some View {
        Button {
            revealPassword.toggle()
        } label: {
            Text(revealPassword ? "Verbergen" : "Zeigen")
                .font(JobBridgeTypography.detail)
                .frame(minWidth: 44, minHeight: 44, alignment: .trailing)
                .contentShape(.rect)
        }
        .buttonStyle(.borderless)
        .tint(JobBridgeTheme.accent)
        .accessibilityLabel(revealPassword ? "Passwort verbergen" : "Passwort anzeigen")
    }

    private func fieldLabel(_ field: Field) -> some View {
        Text(field.title)
            .font(JobBridgeTypography.label)
            .fixedSize(horizontal: false, vertical: true)
            .onTapGesture { focused = field }
            .accessibilityHidden(true)
    }

    private func input<Content: View>(_ field: Field, @ViewBuilder content: () -> Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 13, style: .continuous)
        let outline = Color.primary.opacity(contrast == .increased ? 0.70 : 0.42)
        return content()
            .textFieldStyle(.plain)
            .font(JobBridgeTypography.body)
            .autocorrectionDisabled()
            #if os(iOS) || os(visionOS)
            .textInputAutocapitalization(.never)
            #endif
            .focused($focused, equals: field)
            .accessibilityLabel(field.title)
            .accessibilityIdentifier(field.rawValue)
            .padding(.horizontal, 15)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
            .background {
                shape.fill(JobBridgeTheme.fieldSurface)
                    .contentShape(shape)
                    .onTapGesture { focused = field }
                    .accessibilityHidden(true)
            }
            .overlay {
                shape.strokeBorder(focused == field ? JobBridgeTheme.accent : outline,
                                   lineWidth: focused == field ? 2 : 1)
                    .allowsHitTesting(false)
            }
    }

    private var submitButton: some View {
        Button(action: submit) {
            Group {
                if submitting {
                    ProgressView().controlSize(.small)
                } else {
                    JobBridgeButtonLabel(title: "Einloggen")
                }
            }
            .frame(maxWidth: .infinity, minHeight: 27)
        }
        .jobBridgePrimaryAction()
        .disabled(submitting || trimmedEmail.isEmpty || password.isEmpty)
        .accessibilityLabel(submitting ? "Anmeldung läuft" : "Einloggen")
        .accessibilityIdentifier("login.submit")
    }

    private func submit() {
        guard !submitting, !trimmedEmail.isEmpty, !password.isEmpty else { return }
        let parts = trimmedEmail.split(separator: "@", omittingEmptySubsequences: false)
        guard parts.count == 2, parts.allSatisfy({ !$0.isEmpty }), !trimmedEmail.contains(where: \.isWhitespace) else {
            errorMessage = "Gib eine vollständige E-Mail-Adresse ein."
            focused = .email
            return
        }
        errorMessage = nil
        focused = nil
        submitting = true
    }
}
