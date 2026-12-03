#if os(iOS)
import SwiftUI
import Supabase
import UserNotifications
import UIKit

struct PushSettingsView: View {
    @ObservedObject private var notifications = JobBridgeNotifications.shared
    @EnvironmentObject private var session: JobBridgeSessionStore
    @Environment(\.openURL) private var openURL

    var body: some View {
        Form {
            Section {
                Toggle("Push-Mitteilungen", isOn: Binding(
                    get: { notifications.enabled == true },
                    set: { value in Task { await notifications.setEnabled(value) } }
                ))
                .disabled(notifications.enabled == nil || notifications.saving)
                if notifications.permission == .denied || (notifications.enabled == true && !notifications.hasPermission) {
                    if notifications.permission == .notDetermined {
                        Button("Auf diesem iPhone erlauben") { Task { await notifications.setEnabled(true) } }
                    } else {
                        Button("iOS-Mitteilungseinstellungen öffnen") {
                            if let url = URL(string: UIApplication.openNotificationSettingsURLString) { openURL(url) }
                        }
                    }
                }
            } footer: {
                if notifications.permission == .denied {
                    Text("Mitteilungen sind auf diesem iPhone in den Systemeinstellungen ausgeschaltet.")
                } else {
                    Text("Erhalte neue Nachrichten und wichtige Änderungen zu deinen Aufträgen.")
                }
            }
            if notifications.enabled == true {
                Section {
                    Picker("Nachrichtenvorschau", selection: Binding(
                        get: { notifications.preview },
                        set: { value in Task { await notifications.setPreview(value) } }
                    )) {
                        ForEach(ChatPushPreview.allCases, id: \.self) { value in Text(verbatim: value.title).tag(value) }
                    }
                    .disabled(notifications.saving)
                } footer: {
                    Text("Die Vorschau legt fest, was eine Chat-Mitteilung über das Gespräch verrät.")
                }
            }
            if let error = notifications.error {
                Section {
                    Text(verbatim: error).foregroundStyle(.secondary)
                    Button("Erneut versuchen") {
                        if let owner = session.userID { Task { await notifications.refresh(owner) } }
                    }
                }
            }
            if let owner = session.userID {
                Section {
                    NavigationLink("Letzte Mitteilungen") { NotificationListView(owner: owner) }
                }
            }
        }
        .navigationTitle("Mitteilungen")
        .task { if let id = session.userID { await notifications.refresh(id) } }
    }
}

struct ChatMuteToggle: View {
    let conversation: MemberConversation
    @EnvironmentObject private var session: JobBridgeSessionStore
    @State private var muted: Bool?
    @State private var saving = false
    @State private var failed = false

    private var params: [String: AnyJSON] {
        ["p_conversation": .string(conversation.id.uuidString), "p_kind": .string(conversation.isDirect ? "direct" : "job")]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle(isOn: Binding(get: { muted ?? false }, set: { setting in Task { await save(setting) } })) {
                Label("Chat stummschalten", systemImage: muted == true ? "bell.slash.fill" : "bell")
                    .foregroundStyle(.primary)
            }
            .toggleStyle(.switch)
            .tint(JobBridgeTheme.buttonBlue)
            .frame(minHeight: 44)
            .disabled(muted == nil || saving)
            if failed {
                Button("Einstellung erneut laden") { Task { await load() } }.font(.footnote)
            }
        }
        .task(id: conversation.id) { await load() }
    }

    private func load() async {
        do {
            let value: Bool = try await JobBridgeSupabaseClient.shared.rpc("chat_push_thread_muted", params: params).execute().value
            if !Task.isCancelled { muted = value; failed = false }
        } catch { if !Task.isCancelled { failed = true } }
    }

    private func save(_ value: Bool) async {
        guard !saving, let owner = session.userID, let auth = JobBridgeSupabaseClient.shared.auth.currentSession,
              auth.user.id == owner, !auth.isExpired else { return }
        saving = true
        defer { saving = false }
        var values = params
        values["p_muted"] = .bool(value)
        values["p_owner"] = .string(owner.uuidString)
        do {
            try await JobBridgeSupabaseClient.shared.rpc("chat_push_set_thread_muted", params: values).execute()
            muted = value
            failed = false
        } catch { failed = true }
    }
}
#endif
