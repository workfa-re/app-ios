import CoreText
import MapKit
import SwiftUI

struct JobDetailView: View {
    let job: MemberJob
    let profile: MemberProfile
    var onApplicationConfirmed: (UUID) -> Void = { _ in }

    @EnvironmentObject private var session: JobBridgeSessionStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase

    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .title2) private var inlineTitleSize: CGFloat = 24
    @State private var titleVisible = true
    @State private var readiness: JobApplicationReadiness?
    @State private var relatedConversation: MemberConversation?
    @State private var destination: MemberConversation?
    @State private var formPresented = false
    @State private var draftMessage = ""
    @State private var openAfterDismissal: UUID?
    @State private var loadingConversation = false
    @State private var actionError: String?
    @State private var loadError: String?
    @State private var needsBuyerPayment = false
    @State private var loadToken: UUID?
    @State private var hasConfirmed = false
    @State private var fetchedCreator: JobCreator?
    @State private var creatorFailed = false

    private let applications = JobApplicationService()

    var body: some View {
        GeometryReader { proxy in
            detail(inlineTitle: fitsBesideBackButton(in: proxy.size.width))
        }
    }

    private func fitsBesideBackButton(in width: CGFloat) -> Bool {
        #if os(iOS) || os(visionOS)
        guard !typeSize.isAccessibilitySize, !job.title.contains("\n") else { return false }
        let font = CTFontCreateWithName("Geist-Bold" as CFString, inlineTitleSize, nil)
        let text = NSAttributedString(string: job.title, attributes: [.font: font])
        let line = CTLineCreateWithAttributedString(text)
        return ceil(CTLineGetTypographicBounds(line, nil, nil, nil)) <= width - 94
        #else
        return false
        #endif
    }

    private func detail(inlineTitle: Bool) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                heading(inlineTitle: inlineTitle)

                VStack(alignment: .leading, spacing: 28) {
                    VStack(alignment: .leading, spacing: 10) {
                        sectionTitle("Einsatzort")
                        JobAreaView(job: job, profile: profile)
                    }
                    VStack(alignment: .leading, spacing: 9) {
                        sectionTitle("Die Aufgabe")
                        Text(verbatim: taskDescription)
                            .font(JobFeedType.font(size: 17, relativeTo: .body))
                            .lineSpacing(3)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                    }

                    if profile.isProvider {
                        offerInfo
                    } else if let creator = job.creator ?? fetchedCreator {
                        providerLink(creator)
                    } else if creatorFailed {
                        VStack(alignment: .leading, spacing: 6) {
                            sectionTitle("Auftraggeber")
                            Text("Das Profil konnte nicht geladen werden.")
                                .font(.subheadline).foregroundStyle(.secondary)
                            Button("Erneut versuchen") { Task { await loadCreator() } }
                                .frame(minHeight: 44)
                        }
                        .padding(.vertical, 12)
                    }

                    if job.photoURLs.count > 1 {
                        ScrollView(.horizontal) {
                            LazyHStack(alignment: .center, spacing: 10) {
                                ForEach(job.photoURLs, id: \.self) { url in
                                    JobPhotoView(job: job, layout: .detail, overrideURL: url)
                                        .containerRelativeFrame(.horizontal) { width, _ in width * 0.88 }
                                }
                            }.scrollTargetLayout()
                        }
                        .scrollTargetBehavior(.viewAligned).accessibilityLabel("Jobfotos")
                    } else if job.photoURL != nil {
                        JobPhotoView(job: job, layout: .detail)
                    }
                }
                .padding(.horizontal, JobBridgeTheme.pageInset)
                .padding(.top, 26)
                .padding(.bottom, 24)
                .frame(maxWidth: JobBridgeTheme.columnWidth, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
        }
        .background(.background)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                if let actionError {
                    Text(verbatim: actionError).font(.footnote).foregroundStyle(.red)
                        .accessibilityIdentifier("job.detail.error")
                }
                if profile.isProvider { providerAction } else { seekerAction }
            }
            .padding(.horizontal, JobBridgeTheme.pageInset)
            .padding(.vertical, 8)
            .frame(maxWidth: JobBridgeTheme.columnWidth)
            .frame(maxWidth: .infinity)
            .background(.background)
        }
        .navigationTitle(inlineTitle || titleVisible ? "" : job.title)
        #if os(iOS) || os(visionOS)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .toolbar {
            if inlineTitle {
                ToolbarItem(placement: .topBarLeading) {
                    Text(verbatim: job.title)
                        .font(.custom("Geist-Bold", fixedSize: inlineTitleSize))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("job.detail.title")
                }
                .sharedBackgroundVisibility(.hidden)
            }
        }
        .toolbarBackground(JobBridgeTheme.buttonBlue, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
        #endif
        .navigationDestination(item: $destination) { conversation in
            if let userID = session.userID {
                ConversationView(conversation: conversation, userID: userID, onChange: {})
            }
        }
        .sheet(isPresented: $formPresented, onDismiss: resumeAfterApplication) {
            JobApplicationSheet(job: job, message: $draftMessage) { message in
                guard let owner = session.userID else { throw CancellationError() }
                return try await applications.submit(jobID: job.id, userID: owner, message: message)
            } finished: { outcome in
                loadToken = nil
                actionError = nil
                readiness = outcome
                if case let .existing(id) = outcome {
                    openAfterDismissal = id
                    if !hasConfirmed {
                        hasConfirmed = true
                        onApplicationConfirmed(job.id)
                    }
                }
            }
        }
        .task(id: session.userID) { await refresh() }
        .task(id: job.id) { await loadCreator() }
        .refreshable { await refresh() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active, !formPresented, destination == nil { Task { await refresh() } }
        }
        .onChange(of: actionError) { _, text in
            if let text { AccessibilityNotification.Announcement(text).post() }
        }
        #if os(iOS) || os(visionOS)
        .toolbarVisibility(.hidden, for: .tabBar)
        #endif
    }

    private var taskDescription: String {
        if let text = job.description?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
            return text
        }
        return profile.isProvider ? "Keine Beschreibung hinterlegt." : "Die Details kannst du im Gespräch klären."
    }

    private func heading(inlineTitle: Bool) -> some View {
        VStack(alignment: .leading, spacing: 13) {
            if !inlineTitle {
                Text(verbatim: job.title)
                    .font(JobFeedType.font(size: 31, relativeTo: .largeTitle, weight: .semibold))
                    .tracking(-0.9)
                    .foregroundStyle(.white)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("job.detail.title")
                    .onScrollVisibilityChange(threshold: 0.12) { titleVisible = $0 }
            }
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: 14) {
                    compensation.fixedSize()
                    Spacer(minLength: 0)
                    JobCategoryLabel(job: job, onBlue: true).fixedSize()
                }
                VStack(alignment: .leading, spacing: 9) {
                    compensation
                    JobCategoryLabel(job: job, onBlue: true)
                }
            }
            schedule
            if profile.isProvider, let status = job.offerStatus {
                Text(verbatim: status)
                    .font(JobFeedType.font(size: 14, relativeTo: .subheadline, weight: .medium))
                    .accessibilityLabel("Angebotsstatus: " + status)
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, JobBridgeTheme.pageInset)
        .padding(.top, inlineTitle ? 10 : 8)
        .padding(.bottom, 22)
        .frame(maxWidth: JobBridgeTheme.columnWidth, alignment: .leading)
        .frame(maxWidth: .infinity)
        .background(JobBridgeTheme.buttonBlue)
    }

    @ViewBuilder private var compensation: some View {
        if let amount = job.amount {
            let unit = job.payment == "fixed" ? "pauschal" : "pro Stunde"
            let rate = Text(verbatim: amount)
                .font(JobFeedType.font(size: 30, relativeTo: .title, weight: .semibold))
                .monospacedDigit()
            let rateUnit = Text(verbatim: unit)
                .font(JobFeedType.font(size: 15, relativeTo: .subheadline, weight: .medium))
            Text("\(rate) \(rateUnit.foregroundStyle(.white.opacity(0.86)))")
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel("Vergütung: " + amount + " " + unit)
                .accessibilityIdentifier("job.detail.compensation")
        } else {
            Text("Vergütung offen")
                .font(JobFeedType.font(size: 16, relativeTo: .headline, weight: .medium))
                .accessibilityIdentifier("job.detail.compensation")
        }
    }

    private var schedule: some View {
        Label {
            Text(verbatim: job.rhythm)
                .font(JobFeedType.font(size: 16, relativeTo: .body))
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: job.kind == "recurring" ? "repeat" : "calendar")
                .foregroundStyle(.white.opacity(0.88))
                .accessibilityHidden(true)
        }
        .labelStyle(JobDetailLabelStyle())
        .foregroundStyle(.white.opacity(0.88))
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityLabel("Rhythmus: " + job.rhythm)
    }

    private func providerLink(_ creator: JobCreator) -> some View {
        NavigationLink {
            JobProviderProfileView(creator: creator)
        } label: {
            HStack(spacing: 12) {
                JobProviderAvatar(creator: creator, size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Auftraggeber")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        Text(verbatim: creator.name)
                            .font(JobFeedType.font(size: 17, relativeTo: .headline, weight: .semibold))
                        if creator.is_staff == true || creator.provider_verification_status == "verified" {
                            Image(systemName: "checkmark.seal.fill")
                                .font(.footnote).foregroundStyle(JobBridgeTheme.accent)
                                .accessibilityLabel("Verifiziert")
                        }
                    }
                    if creator.is_staff == true {
                        Text("JobBridge Team").font(.caption).foregroundStyle(.secondary)
                    } else if let city = creator.city, !city.isEmpty, city != job.location {
                        Text(verbatim: city).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.forward")
                    .font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .padding(14)
            .background(JobBridgeTheme.canvas, in: .rect(cornerRadius: 17))
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityHint("Öffnet das Auftraggeberprofil.")
        .accessibilityIdentifier("job.detail.provider")
    }

    private var offerInfo: some View {
        VStack(alignment: .leading, spacing: 11) {
            sectionTitle("Dein Angebot")
            if let reach = job.reachLabel { LabeledContent("Reichweite", value: reach) }
            if let published = job.published {
                LabeledContent("Erstellt am") { Text(published, format: .dateTime.day().month(.wide).year()) }
            }
            if providerConversationID != nil || needsBuyerPayment {
                Link("Angebot auf der Website bearbeiten", destination: editURL)
                    .padding(.vertical, 5)
                    .accessibilityIdentifier("job.detail.edit")
            }
            if needsBuyerPayment, providerConversationID != nil {
                Link("Zahlungsmittel hinterlegen", destination: buyerPaymentURL).padding(.vertical, 5)
            }
        }
        .font(.subheadline)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func sectionTitle(_ title: LocalizedStringKey) -> some View {
        Text(title)
            .font(JobFeedType.font(size: 21, relativeTo: .title3, weight: .semibold))
            .tracking(-0.45)
            .foregroundStyle(JobBridgeTheme.accent)
            .accessibilityAddTraits(.isHeader)
    }

    private func actionLabel(_ title: LocalizedStringKey) -> some View {
        Text(title)
            .font(JobFeedType.font(size: 17, relativeTo: .headline, weight: .semibold))
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity, minHeight: 27)
    }

    @ViewBuilder private var providerAction: some View {
        if let id = providerConversationID {
            conversationButton(id: id)
        } else if needsBuyerPayment {
            Text("Vor der Veröffentlichung benötigt dein Konto ein Zahlungsmittel.")
                .font(.footnote).foregroundStyle(.secondary)
            Link(destination: buyerPaymentURL) { actionLabel("Zahlungsmittel hinterlegen") }
                .jobBridgePrimaryAction()
        } else {
            if let loadError {
                Button("Gespräche erneut laden") { Task { await refresh() } }
                    .accessibilityHint(loadError)
            }
            Link(destination: editURL) {
                actionLabel(job.status == "draft" ? "Entwurf auf der Website bearbeiten" : "Angebot auf der Website bearbeiten")
            }
            .jobBridgePrimaryAction()
            .accessibilityIdentifier("job.detail.edit")
        }
    }

    @ViewBuilder private var seekerAction: some View {
        if let readiness {
            switch readiness {
            case .ready:
                Button {
                    actionError = nil
                    formPresented = true
                } label: { actionLabel("Jetzt bewerben") }
                .jobBridgePrimaryAction()
                .accessibilityIdentifier("job.detail.apply")
            case let .existing(id): conversationButton(id: id)
            case .guardianRequired:
                Text("Für deine Bewerbung brauchst du die Freigabe eines Elternteils.")
                    .font(.footnote).foregroundStyle(.secondary)
                Link(destination: URL(string: "https://app.workfa.re/app-home/profile#linked-accounts-heading")!) {
                    actionLabel("Elternfreigabe einholen")
                }
                .jobBridgePrimaryAction()
                .accessibilityIdentifier("job.detail.guardian")
            case .payoutRequired:
                Text("Hinterlege dein Auszahlkonto, bevor du dich bewirbst.")
                    .font(.footnote).foregroundStyle(.secondary)
                Link(destination: JobApplicationService.payoutURL(jobID: job.id)) {
                    actionLabel("Auszahlkonto einrichten")
                }
                .jobBridgePrimaryAction()
                .accessibilityIdentifier("job.detail.payout")
            case let .unavailable(reason):
                Text(verbatim: reason).font(.footnote).foregroundStyle(.secondary)
                Button { dismiss() } label: { actionLabel("Zurück zu den Jobs") }
                    .jobBridgeSecondaryAction()
            }
        } else if let loadError {
            Text(verbatim: loadError).font(.footnote).foregroundStyle(.secondary)
            Button { Task { await refresh() } } label: { actionLabel("Erneut versuchen") }
                .jobBridgeSecondaryAction()
        } else {
            ProgressView("Verfügbarkeit prüfen").frame(maxWidth: .infinity, minHeight: 44)
        }
    }

    private func conversationButton(id: UUID) -> some View {
        Button {
            Task { await openConversation(id: id) }
        } label: {
            if loadingConversation {
                ProgressView().frame(maxWidth: .infinity, minHeight: 27)
            } else {
                actionLabel(relatedConversation?.canWrite == false ? "Verlauf ansehen" : "Gespräch öffnen")
            }
        }
        .jobBridgePrimaryAction()
        .disabled(loadingConversation)
        .accessibilityIdentifier("job.detail.conversation")
    }

    private var providerConversationID: UUID? { relatedConversation?.id ?? job.active?.first?.id }
    private var editURL: URL {
        URL(string: "https://app.workfa.re/app-home/offers/edit")!.appending(path: job.id.uuidString.lowercased())
    }
    private var buyerPaymentURL: URL {
        let path = "/app-home/offers/edit/" + job.id.uuidString.lowercased() + "?resume=payment"
        return URL(string: "https://app.workfa.re/app-home/settings/payments")!.appending(queryItems: [.init(name: "returnTo", value: path)])
    }

    private func refresh() async {
        guard let owner = session.userID else { return }
        let token = UUID()
        loadToken = token
        loadError = nil
        do {
            if profile.isProvider {
                async let history = applications.providerHistory(jobID: job.id, userID: owner)
                async let payment = buyerPaymentRequired(owner: owner)
                let (conversation, paymentNeeded) = try await (history, payment)
                guard !Task.isCancelled, loadToken == token, session.userID == owner else { return }
                relatedConversation = conversation
                needsBuyerPayment = paymentNeeded
            } else {
                let state = try await applications.readiness(jobID: job.id, userID: owner)
                guard !Task.isCancelled, loadToken == token, session.userID == owner else { return }
                readiness = state
                if case let .existing(id) = state {
                    let conversation = try? await applications.conversation(applicationID: id)
                    guard !Task.isCancelled, loadToken == token, session.userID == owner else { return }
                    relatedConversation = conversation
                }
            }
        } catch {
            guard !Task.isCancelled, loadToken == token, session.userID == owner else { return }
            if !profile.isProvider { readiness = nil }
            loadError = error.localizedDescription
        }
    }

    private func loadCreator() async {
        guard !profile.isProvider, job.creator == nil, fetchedCreator == nil, let owner = session.userID else { return }
        creatorFailed = false
        do {
            let creator = try await JobBridgeMemberData().visibleCreator(for: job.id)
            guard !Task.isCancelled, session.userID == owner else { return }
            fetchedCreator = creator
        } catch {
            guard !Task.isCancelled, session.userID == owner else { return }
            creatorFailed = true
        }
    }

    private func buyerPaymentRequired(owner: UUID) async -> Bool {
        guard ["draft", "closed"].contains(job.status ?? ""), job.completedAt == nil, job.filledBy == nil else { return false }
        let overview = try? await WorkfarePayData.overview(owner: owner, role: "job_provider")
        guard case let .buyer(settings) = overview, settings.kind != .disabled else { return false }
        return settings.featureEnabled && !settings.buyerReady
    }

    private func resumeAfterApplication() {
        guard let id = openAfterDismissal else { return }
        openAfterDismissal = nil
        Task { await openConversation(id: id) }
    }

    private func openConversation(id: UUID) async {
        guard !loadingConversation, let owner = session.userID else { return }
        loadingConversation = true
        actionError = nil
        defer { loadingConversation = false }
        do {
            let conversation = try await applications.conversation(applicationID: id)
            guard !Task.isCancelled, session.userID == owner else { return }
            relatedConversation = conversation
            destination = conversation
        } catch {
            guard !Task.isCancelled, session.userID == owner else { return }
            actionError = "Das Gespräch konnte nicht geladen werden. Bitte versuche es erneut."
        }
    }
}

private struct JobDetailLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            configuration.icon.frame(width: 21)
            configuration.title
        }
    }
}

private struct JobAreaView: View {
    let job: MemberJob
    let profile: MemberProfile
    @State private var expandsMap = false

    private var location: String {
        job.location ?? (job.coordinate == nil ? "Ort nach Absprache" : "Ungefähre Lage")
    }

    private var otherMarket: String? {
        guard !profile.isProvider, job.marketID != profile.marketID,
              let name = job.marketName, name != job.location else { return nil }
        return "Markt " + name
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                JobLocationLine(job: job, profile: profile)
                    .font(JobFeedType.font(size: 18, relativeTo: .headline, weight: .medium))
                    .accessibilityIdentifier("job.detail.location")
                if let otherMarket { Text(verbatim: otherMarket).font(.footnote).foregroundStyle(.secondary) }
            }
            if let coordinate = job.coordinate {
                // Both maps show the same approximate area, including after zooming.
                let center = CLLocationCoordinate2D(
                    latitude: (coordinate.latitude * 200).rounded() / 200,
                    longitude: (coordinate.longitude * 200).rounded() / 200
                )
                Button { expandsMap = true } label: {
                    JobLocationMap(point: center, isPreview: true)
                        .frame(height: 145)
                        .clipShape(.rect(cornerRadius: 17))
                        .allowsHitTesting(false)
                        .overlay(alignment: .topLeading) {
                            Text("Ungefähre Lage")
                                .font(.caption.weight(.medium))
                                .padding(.horizontal, 9).padding(.vertical, 5)
                                .background(.regularMaterial, in: .capsule)
                                .padding(9)
                                .accessibilityHidden(true)
                        }
                        .overlay(alignment: .topTrailing) {
                            Image(systemName: "arrow.up.left.and.arrow.down.right")
                                .font(.footnote.weight(.semibold))
                                .frame(width: 32, height: 32)
                                .glassEffect(.regular, in: .circle)
                                .padding(9)
                        }
                        .contentShape(.rect(cornerRadius: 17))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Karte für " + location + " vergrößern")
                .accessibilityHint("Zeigt die ungefähre Umgebung.")
                .accessibilityIdentifier("job.detail.map")
                .sheet(isPresented: $expandsMap) {
                    JobMapSheet(point: center, location: job.locationLine(for: profile))
                }
            }
        }
    }
}

private struct JobLocationMap: View {
    let point: CLLocationCoordinate2D
    let isPreview: Bool
    private let region: MKCoordinateRegion
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var camera: MapCameraPosition

    init(point: CLLocationCoordinate2D, isPreview: Bool = false) {
        self.point = point
        self.isPreview = isPreview
        let area = MKCoordinateRegion(center: point, latitudinalMeters: 2200, longitudinalMeters: 2200)
        region = area
        _camera = State(initialValue: .region(area))
    }

    var body: some View {
        Map(position: $camera, interactionModes: isPreview ? [] : [.pan, .zoom]) {
            MapCircle(center: point, radius: 400)
                .foregroundStyle(JobBridgeTheme.accent.opacity(0.14))
                .stroke(JobBridgeTheme.accent.opacity(0.55), lineWidth: 1)
        }
        .mapStyle(.standard(elevation: .flat, pointsOfInterest: .excludingAll))
        .accessibilityLabel("Ungefähre Umgebung des Jobs")
        .accessibilityIdentifier("job.map.interactive")
        .overlay(alignment: .topTrailing) {
            if !isPreview, camera.positionedByUser {
                Button {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.28)) {
                        camera = .region(region)
                    }
                } label: {
                    Image(systemName: "scope").frame(width: 32, height: 32)
                }
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
                .padding(12)
                .accessibilityLabel("Einsatzgebiet zentrieren")
                .accessibilityIdentifier("job.map.recenter")
            }
        }
    }
}

private struct JobMapSheet: View {
    let point: CLLocationCoordinate2D
    let location: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            JobLocationMap(point: point)
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    VStack(alignment: .leading, spacing: 5) {
                        Label(location ?? "Ungefähre Lage", systemImage: "mappin")
                            .font(.headline)
                        Text("Der Kreis zeigt die ungefähre Umgebung. Den genauen Treffpunkt klärt ihr im Gespräch.")
                            .foregroundStyle(.secondary).font(.subheadline)
                    }
                    .padding(18)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.regularMaterial)
                }
                .jobBridgeNavigationTitle("Jobkarte")
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Fertig") { dismiss() }
                            .accessibilityIdentifier("job.map.close")
                    }
                }
        }
        .presentationDetents([.large])
    }
}
