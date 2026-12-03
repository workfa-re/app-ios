import SwiftUI
import Supabase

struct ChatDetailsView: View {
    let conversation: MemberConversation
    let userID: UUID
    let onChange: () -> Void
    @State private var activity: ChatActivity?
    @State private var address: String?
    @State private var failed = false
    @State private var action: ActivityAction?
    @State private var refreshKey = 0

    var body: some View {
        List {
            if let a = activity {
                Section {
                    VStack(alignment: .leading, spacing: 15) {
                        Text(verbatim: a.job?.title ?? conversation.title)
                            .font(.title2.bold()).accessibilityAddTraits(.isHeader)
                        if let stage = a.stage { ChatProgress(stage: stage, provider: a.job?.posted_by == userID) }
                        else {
                            Text(a.label).font(.subheadline.weight(.semibold))
                            if let reason = a.closed_reason, !reason.isEmpty { Text(reason).foregroundStyle(.secondary) }
                        }
                    }.frame(maxWidth: .infinity,alignment: .leading).padding(.vertical, 4)
                }
                appointments(a)
                if let job = a.job {
                    Section("Zum Auftrag") {
                        if let wage = job.wage_hourly {
                            LabeledContent("Vergütung", value: wage.formatted(.currency(code: "EUR").locale(Locale(identifier: "de_DE"))) + (job.payment_type == "fixed" ? " pauschal" : " / Std."))
                        }
                        LabeledContent("Häufigkeit", value: job.job_kind == "recurring" ? "Regelmäßig" : "Einmalig")
                        if let place = address ?? job.public_location_label, !place.isEmpty { LabeledContent("Treffpunkt", value: place) }
                        if let desc = job.description, !desc.isEmpty { Text(verbatim: desc).font(.body).padding(.vertical, 3) }
                    }
                }
                Section("Kontakt") {
                    NavigationLink { ChatPartnerProfile(conversation: conversation) } label: {
                        HStack(spacing: 10) { ChatAvatar(conversation: conversation,size: 38); Text(conversation.partner ?? "Profil öffnen").font(.headline) }
                    }
                }
                actions(a)
            } else if failed { Button("Details erneut laden") { refreshKey += 1 } }
            else { ProgressView("Jobdetails laden") }
        }
        .navigationTitle("Jobdetails")
        .refreshable { await load() }
        .task(id: refreshKey) { await load() }
        .sheet(item: $action) { selected in
            ChatActivityActionView(action: selected, applicationID: conversation.id) {
                action = nil; refreshKey += 1; onChange()
            }
        }
    }

    @ViewBuilder private func appointments(_ a: ChatActivity) -> some View {
        let provider = a.job?.posted_by == userID
        let managing = a.active && a.status == "accepted" && a.engagement?.status == "active"
        Section("Termine") {
            ForEach(a.appointments) { app in
                VStack(alignment: .leading,spacing: 4) {
                    Text(app.starts_at.formatted(date: .abbreviated,time: .shortened)).font(.headline)
                    if let end = app.ends_at { Text("Bis " + end.formatted(date: .abbreviated,time: .shortened)).font(.subheadline) }
                    if let note = app.note, !note.isEmpty { Text(note).foregroundStyle(.secondary) }
                }
                if managing {
                    Button(provider ? "Termin bearbeiten" : "Änderung anfragen") {
                        action = .init(provider ? "update" : "propose", provider ? "Termin bearbeiten" : "Änderung anfragen", target: app.id, date: app.starts_at, end: app.ends_at, note: app.note)
                    }.disabled(!provider && !a.pending.isEmpty)
                    if provider { Button("Termin absagen",role: .destructive) { action = .init("cancel","Termin absagen",target: app.id) } }
                }
            }
            ForEach(a.pending) { p in
                Text("Vorgeschlagen für " + p.starts_at.formatted(date: .abbreviated,time: .shortened))
                if let note = p.note, !note.isEmpty { Text(note).foregroundStyle(.secondary) }
                if managing {
                    if p.requested_by == userID { Button("Vorschlag zurückziehen") { action = .init("withdraw","Vorschlag zurückziehen",target: p.id) } }
                    else if provider {
                        Button("Termin bestätigen") { action = .init("accept","Termin bestätigen",target: p.id) }
                        Button("Vorschlag ablehnen") { action = .init("decline","Vorschlag ablehnen",target: p.id) }
                    }
                }
            }
            if a.active && a.status != "accepted" {
                if provider { Button("Termin vereinbaren") { action = .init("confirm","Termin vereinbaren") } }
                else { Text("Stimme den ersten Termin im Chat mit dem Anbieter ab.").foregroundStyle(.secondary) }
            } else if managing && (a.job?.job_kind == "recurring" || a.appointments.isEmpty) {
                Button(provider ? "Weiteren Termin vereinbaren" : "Termin anfragen") {
                    action = .init(provider ? "add" : "propose",provider ? "Weiteren Termin vereinbaren" : "Termin anfragen")
                }.disabled(!provider && !a.pending.isEmpty)
            } else if a.appointments.isEmpty && a.pending.isEmpty { Text("Kein Termin vereinbart").foregroundStyle(.secondary) }
        }
    }

    @ViewBuilder private func actions(_ a: ChatActivity) -> some View {
        let provider = a.job?.posted_by == userID
        Section("Aktionen") {
            Button("Person melden") { action = .init("report","Person melden") }
            if a.active {
                if provider && a.status == "accepted" && a.engagement?.status == "active" {
                    Button("Auftrag abschließen") { action = .init("complete","Auftrag abschließen") }
                }
                Button(provider ? "Bewerbung ablehnen" : "Bewerbung zurückziehen",role: .destructive) {
                    action = .init(provider ? "reject" : "leave",provider ? "Bewerbung ablehnen" : "Bewerbung zurückziehen")
                }
            } else if a.conversation_state == "closed", a.close_action != "waitlist_retired", let closer = a.closed_by {
                if closer == userID {
                    Button("Chat wieder öffnen") { action = .init("reopen","Chat wieder öffnen") }
                    ForEach(a.reopenings.filter { $0.closure_version == a.closure_version && $0.status == "pending" && $0.requested_by != userID }) { req in
                        Text(req.message)
                        Button("Öffnungsanfrage annehmen") { action = .init("allow","Öffnungsanfrage annehmen",target: req.id) }
                        Button("Öffnungsanfrage ablehnen") { action = .init("deny","Öffnungsanfrage ablehnen",target: req.id) }
                    }
                } else if ["provider_rejected","seeker_withdrew","engagement_completed","engagement_cancelled"].contains(a.close_action ?? "")
                            && !a.reopenings.contains(where: { $0.closure_version == a.closure_version && $0.requested_by == userID }) {
                    Button("Wiederöffnung anfragen") { action = .init("request","Wiederöffnung anfragen") }
                }
            }
        }
    }

    private func load() async {
        do {
            let result = try await ChatActivityService.activity(conversation.id)
            activity = result; failed = false
            if let job = result.job {
                struct Location: Decodable { let address_full: String? }
                let rows: [Location]? = try? await ChatActivityService.client.rpc("get_authorized_job_location",params: ["p_job_id":job.id]).execute().value
                address = rows?.first?.address_full
            }
        } catch { if !Task.isCancelled { failed = true } }
    }
}

private struct ChatProgress: View {
    let stage: Int
    let provider: Bool

    private var nextAction: String? {
        switch stage {
        case 0: "Eine Bewerbung reserviert den Auftrag."
        case 1: provider ? "Vereinbare einen Termin oder gib den Auftrag wieder frei." : "Stimme den ersten Termin mit dem Anbieter ab."
        case 2: provider ? "Nach dem Einsatz kannst du den Auftrag abschließen." : "Termine und Änderungen klärt ihr im Chat."
        default: nil
        }
    }

    var body: some View {
        let labels = ChatActivity.stages
        let label = labels[stage]
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(verbatim: label).font(.headline).foregroundStyle(JobBridgeTheme.accent)
                Spacer()
                Text("\(stage + 1) von \(labels.count)").font(.caption).foregroundStyle(.secondary)
            }
            ProgressView(value: Double(stage + 1), total: Double(labels.count))
                .progressViewStyle(.linear).tint(JobBridgeTheme.accent)
            if let nextAction {
                Text(verbatim: nextAction).font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Auftragsfortschritt")
        .accessibilityValue("Schritt \(stage + 1) von \(labels.count), \(label)")
        .accessibilityHint(nextAction ?? "")
    }
}

private struct ActivityAction: Identifiable {
    let key,title: String
    let target: UUID?
    let date,end: Date?
    let note: String?
    var id: String { key + (target?.uuidString ?? "") }
    init(_ key: String,_ title: String,target: UUID? = nil,date: Date? = nil,end: Date? = nil,note: String? = nil) {
        self.key=key; self.title=title; self.target=target; self.date=date; self.end=end; self.note=note
    }
    var schedules: Bool { ["confirm","propose","update","add"].contains(key) }
}

private struct ChatActivityActionView: View {
    let action: ActivityAction
    let applicationID: UUID
    let finished: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var start: Date
    @State private var end: Date
    @State private var hasEnd: Bool
    @State private var note: String
    @State private var reason = "inappropriate"
    @State private var busy = false
    @State private var failure: String?
    init(action: ActivityAction,applicationID: UUID,finished: @escaping () -> Void) {
        self.action=action; self.applicationID=applicationID; self.finished=finished
        let start = action.date ?? Date.now.addingTimeInterval(3600)
        _start=State(initialValue:start); _end=State(initialValue:action.end ?? start.addingTimeInterval(3600))
        _hasEnd=State(initialValue:action.end != nil); _note=State(initialValue:action.note ?? "")
    }
    var body: some View {
        NavigationStack {
            Form {
                if action.schedules {
                    DatePicker("Beginn",selection: $start,in: Date.now...)
                    Toggle("Endzeit angeben",isOn: $hasEnd)
                    if hasEnd { DatePicker("Ende", selection: $end,in: start...) }
                }
                if action.key == "report" {
                    Picker("Grund",selection:$reason) {
                        ForEach([("inappropriate","Unangemessener Inhalt"),("harassment","Belästigung"),("fraud","Betrugsverdacht"),("safety","Sicherheitsbedenken"),("spam","Spam"),("other","Anderer Grund")],id: \.0) { Text($0.1).tag($0.0) }
                    }
                }
                if action.schedules || ["request","report","leave","reject","complete"].contains(action.key) {
                    Section(action.key == "request" ? "Begründung (mindestens 10 Zeichen)" : "Anmerkung (optional)") {
                        TextField("Anmerkung",text:$note,axis:.vertical).labelsHidden().lineLimit(2...5)
                    }
                }
                if let failure { Text(failure).foregroundStyle(.red) }
                Button(action.title) { Task { await submit() } }
                    .disabled(busy || (action.key == "request" && note.trimmingCharacters(in:.whitespacesAndNewlines).count < 10)
                              || (action.schedules && (start < Date.now || (hasEnd && end <= start))))
            }.navigationTitle(action.title)
            .toolbar { ToolbarItem(placement:.cancellationAction) { Button("Abbrechen") { dismiss() }.disabled(busy) } }
        }.interactiveDismissDisabled(busy).presentationDragIndicator(.visible)
    }
    private func submit() async {
        guard !busy else { return }; busy=true; defer { busy=false }
        var params = ["p_application_id":applicationID.uuidString]
        let note = note.trimmingCharacters(in:.whitespacesAndNewlines)
        let name: String
        switch action.key {
        case "confirm": name="confirm_job_engagement"; params["p_timezone"]=TimeZone.current.identifier
        case "report": name="report_activity_item_scoped"; params["p_scope"]="person"; params["p_reason_code"]=reason; params["p_details"]=note
        case "leave": name="withdraw_application"; params["p_reason"]=note
        case "reject": name="reject_application"; params["p_reason"]=note
        case "complete": name="complete_job_engagement"; params["p_reason"]=note
        case "request": name="request_conversation_reopen"; params["p_message"]=note
        case "reopen": name="reopen_application"
        case "allow","deny":
            name="respond_to_conversation_reopen_request"
            params=["p_request_id":action.target!.uuidString,"p_accept":action.key == "allow" ? "true" : "false"]
        default:
            name="manage_job_appointment"; params["p_action"]=action.key
            if let target = action.target { params[["accept","decline","withdraw"].contains(action.key) ? "p_request_id" : "p_appointment_id"]=target.uuidString }
        }
        if action.schedules {
            params["p_starts_at"]=start.ISO8601Format(); if hasEnd { params["p_ends_at"]=end.ISO8601Format() }; params["p_note"]=note
        }
        do {
            if action.key == "report" { params["p_reported_user_id"]=try await ChatActivityService.person(applicationID).profile_id.uuidString }
            _ = try await ChatActivityService.mutate(name,params)
            finished()
        } catch { failure = (error as? ConversationError)?.reason ?? "Die Änderung konnte nicht gespeichert werden. Prüfe den aktuellen Jobstatus und versuche es erneut." }
    }
}
