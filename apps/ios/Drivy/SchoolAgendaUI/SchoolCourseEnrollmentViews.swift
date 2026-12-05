import SwiftUI
import UIKit

/// Fiche d’un cours vue par l’élève : statut, séances et commandes.
struct SchoolCourseLearnerView: View {
    @Bindable var model: SchoolCourseLearnerWorkspace
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @State private var review: SchoolCourseEnrollmentReview?
    @State private var confirmsCancel = false
    /// Refus ou sortie d’attente à confirmer (#223) : rien ne part avant le second appui.
    @State private var release: SchoolCourseRelease?

    private var zone: String { model.timeZone }

    var body: some View {
        NavigationStack {
            Form {
                if let message = model.errorMessage {
                    Section { DrivyFormMessage(text: message, tone: .danger) }.drivyFormRows()
                }
                if let confirmation = model.confirmation {
                    Section { DrivyFormMessage(text: confirmation, tone: .success) }.drivyFormRows()
                }
                if let series = model.series, let me = model.me {
                    content(series, me)
                } else if model.isLoading || model.errorMessage == nil {
                    Section { DrivyLoadingState(title: "Chargement…") }.drivyFormRows()
                } else {
                    Section { Button("Réessayer") { Task { await model.load() } } }.drivyFormRows()
                }
            }
            .scrollContentBackground(.hidden)
            .frame(maxWidth: SchoolFormLayout.maxWidth).frame(maxWidth: .infinity).background(DrivyTheme.canvas)
            .navigationTitle(model.series?.title ?? "Cours collectif").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Fermer") { dismiss() } } }
            .task { await model.load() }
            .refreshable { await model.load() }
            // Place proposée : une relecture à son échéance et au retour dans l’app, sans interrogation répétée (#224).
            .task(id: model.me?.offer?.expiry) {
                await model.waitForOfferExpiry()
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active, model.me?.state == .offered { Task { await model.load() } }
            }
            .onChange(of: model.errorMessage) { _, message in
                if let message { UIAccessibility.post(notification: .announcement, argument: message) }
            }
            .onChange(of: model.confirmation) { _, message in
                if let message { UIAccessibility.post(notification: .announcement, argument: message) }
            }
            .sheet(item: $review) { review in
                SchoolCourseEnrollmentReviewView(model: model, review: review)
            }
            .confirmationDialog("Annuler l’inscription ?", isPresented: $confirmsCancel, titleVisibility: .visible) {
                if let enrollment = model.me?.enrollment {
                    Button("Annuler l’inscription", role: .destructive) {
                        model.submit(.cancel(enrollmentID: enrollment.id, version: enrollment.version))
                    }
                }
                Button("Garder l’inscription", role: .cancel) {}
            } message: { Text(SchoolCourseEnrollmentFormat.cancellationMessage(model.series?.occurrences.count ?? 1)) }
            .confirmationDialog(release?.title ?? "", isPresented: Binding(get: { release != nil }, set: { if !$0 { release = nil } }),
                                titleVisibility: .visible, presenting: release) { release in
                // L’état peut avoir changé depuis l’ouverture : rien ne part si la place ou l’attente n’est plus la même.
                if release.isCurrent(in: model.me) {
                    Button(release.confirmTitle, role: .destructive) { model.submit(release.action) }
                }
                Button(release.keepTitle, role: .cancel) {}
            } message: { release in Text(release.message(courseTitle: model.series?.title)) }
        }
        .tint(DrivyTheme.accent)
    }

    @ViewBuilder private func content(_ series: SchoolCourseSeries, _ me: SchoolCourseLearnerState) -> some View {
        Section {
            Text(SchoolCourseEnrollmentFormat.status(me, zone: zone, now: model.serverNow)).font(.headline)
            .accessibilityIdentifier("course-learner-status")
            pendingLine
            if let next = SchoolCoursePresentation.nextOccurrence(series, now: model.serverNow) {
                Label(SchoolPlanningFormat.interval(next.startsAt, next.endsAt, zone: zone), systemImage: "calendar")
                    .monospacedDigit().fixedSize(horizontal: false, vertical: true)
            }
            if let location = SchoolCoursePresentation.text(series.location) { Label(location, systemImage: "mappin.and.ellipse") }
            if let language = SchoolCourseLanguage.phrase(for: series.teachingLanguage) {
                Label(language, systemImage: "character.bubble").accessibilityIdentifier("course-learner-language")
            }
            Text("\(series.occurrences.count) \(series.occurrences.count == 1 ? "séance" : "séances") · \(SchoolCourseFormat.duration(minutes: series.totalMinutes))")
                .foregroundStyle(DrivyTheme.muted)
            if me.state == .available || me.state == .full {
                Text(SchoolCourseFormat.seats(series.remainingSeats)).monospacedDigit()
            }
        }
            .drivyFormRows()
        actions(series, me)
        if let about = SchoolCoursePresentation.text(series.description) {
            Section {
                Text(about).fixedSize(horizontal: false, vertical: true)
            } header: { Text("À propos").drivyFormSectionHeader() }
            .drivyFormRows()
        }
        Section {
            DisclosureGroup("Toutes les séances") {
                SchoolCourseDatesContent(series: series, timeZone: zone)
            }
            if let deadline = me.enrollment?.deadline ?? SchoolLesson.date(series.selfCancellationDeadline) {
                LabeledContent("Annulable jusqu’au") {
                    Text(SchoolCourseEnrollmentFormat.deadline(deadline, zone: zone)).multilineTextAlignment(.trailing)
                }
                .accessibilityIdentifier("course-cancel-deadline")
            }
            DisclosureGroup("Conditions d’inscription") {
                Text("Inscription pour \(SchoolCourseEnrollmentFormat.sessions(series.occurrences.count)).")
                Text("Paiement sur place")
                if let conditions = SchoolCoursePresentation.text(series.conditions) { Text(conditions).fixedSize(horizontal: false, vertical: true) }
            }
        } header: { Text("Détails").drivyFormSectionHeader() }
            .drivyFormRows()
    }

    /// Demande en cours, dite à part de l’état de l’école : jamais « Inscrit » avant sa réponse.
    @ViewBuilder private var pendingLine: some View {
        if let pending = model.pending {
            switch pending.state {
            case .sending:
                HStack(spacing: DrivySpacing.xs) {
                    ProgressView().accessibilityHidden(true)
                    Text(pending.title).foregroundStyle(DrivyTheme.muted)
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("course-learner-pending")
            case .uncertain(let message):
                VStack(alignment: .leading, spacing: DrivySpacing.xs) {
                    Label(pending.unconfirmedTitle, systemImage: "exclamationmark.arrow.triangle.2.circlepath")
                        .font(.subheadline.weight(.semibold))
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("course-learner-unconfirmed")
                    Text(message).font(.subheadline).foregroundStyle(DrivyTheme.muted)
                    HStack(spacing: DrivySpacing.xs) {
                        Button("Réessayer") { model.retryPending() }
                            .buttonStyle(DrivySecondaryButtonStyle())
                            .accessibilityHint("Renvoie la même demande, sans doublon")
                            .accessibilityIdentifier("course-learner-retry")
                        Button("Abandonner", role: .destructive) { Task { await model.abandonPending() } }
                            .buttonStyle(DrivySecondaryButtonStyle())
                            .accessibilityHint("Elle a peut-être été enregistrée : la fiche est relue")
                            .accessibilityIdentifier("course-learner-abandon")
                    }
                }
            }
        }
    }

    @ViewBuilder private func actions(_ series: SchoolCourseSeries, _ me: SchoolCourseLearnerState) -> some View {
        Section {
            switch me.state {
            case .available:
                if model.newUseAllowed {
                    primary("S’inscrire", id: "course-enroll") { review = SchoolCourseEnrollmentReview(action: .enroll) }
                } else {
                    closedNote
                }
            case .full:
                if me.waitlistEnabled {
                    if model.newUseAllowed {
                        primary("Rejoindre la liste d’attente", id: "course-join-waitlist") { model.submit(.joinWaitlist) }
                    } else {
                        closedNote
                    }
                }
            case .waiting:
                secondary("Quitter la liste d’attente", id: "course-leave-waitlist") { release = .leaveWaitlist(rank: me.waitlistPosition) }
            case .offered:
                if let offer = me.offer {
                    // Échéance passée sur cet appareil : plus d’acceptation présentée comme disponible ; rien n’est envoyé.
                    if !model.offerAvailable {
                        DrivyActionNote(text: "Le délai pour répondre est passé.")
                    } else {
                        if !model.newUseAllowed {
                            closedNote
                        } else {
                            if model.cancellationClosed() { DrivyActionNote(text: "Le délai d’annulation est passé.") }
                            primary("Accepter la place", id: "course-accept-offer") { review = SchoolCourseEnrollmentReview(action: .accept(offerID: offer.id)) }
                        }
                        secondary("Refuser la place", id: "course-decline-offer") { release = .decline(offerID: offer.id) }
                    }
                }
            case .enrolled:
                if let enrollment = me.enrollment {
                    if enrollment.canSelfCancel {
                        secondary("Annuler l’inscription", id: "course-cancel", role: .destructive) { confirmsCancel = true }
                    } else {
                        DrivyActionNote(text: "Le délai d’annulation est passé.")
                        // L’entrée existante ne propose que les contacts autorisés et n’envoie rien à l’ouverture.
                        SchoolMessagingEntryButton()
                        if let url = SchoolCourseEnrollmentFormat.mailURL(me.contactEmail, courseTitle: series.title) {
                            // Ouvre seulement la messagerie : rien n’est envoyé ni annulé par l’app.
                            secondary("Contacter l’école", id: "course-contact-school") { openURL(url) }
                                .accessibilityHint("Ouvre un e-mail à l’école")
                        } else {
                            DrivyActionNote(text: "Pour annuler, adresse-toi directement à l’école.")
                        }
                    }
                }
            case .completed, .cancelled, .closed:
                EmptyView()
            }
            // Toujours une ligne (#161) : l’état connu, la lecture en cours, ou la panne avec « Réessayer ». Un état
            // inconnu n’est jamais pris pour « non suivi » et aucune bascule ne part avant d’être connu.
            if let following = model.following {
                Button(following ? "Ne plus prévenir" : "Prévenir des prochaines sessions",
                       systemImage: following ? "bell.slash" : "bell") {
                    Task { await model.setFollow(!following) }
                }
                .disabled(model.isBusy || model.isUpdatingFollow)
                .accessibilityValue(model.isUpdatingFollow ? "Envoi en cours" : "")
                .accessibilityIdentifier("course-follow")
            } else if model.followReadFailed && !model.isLoadingFollow {
                HStack(spacing: DrivySpacing.s) {
                    Label("Suivi des prochaines sessions indisponible", systemImage: "bell.badge")
                        .foregroundStyle(DrivyTheme.muted)
                    Spacer(minLength: DrivySpacing.xs)
                    Button("Réessayer") { Task { await model.loadFollow() } }
                        .buttonStyle(.borderless)
                        .accessibilityIdentifier("course-follow-retry")
                }
                .accessibilityElement(children: .contain)
            } else if model.series != nil {
                HStack(spacing: DrivySpacing.s) {
                    Label("Prévenir des prochaines sessions", systemImage: "bell")
                        .foregroundStyle(DrivyTheme.muted)
                    Spacer(minLength: DrivySpacing.xs)
                    ProgressView()
                }
                .accessibilityElement(children: .combine)
                .accessibilityValue("Chargement")
                .accessibilityIdentifier("course-follow-loading")
            }
        }
        .drivyFormRows()
    }

    /// Offre de l’école sans cours collectifs (#455) : aucun engagement nouveau n’est proposé ; refuser, quitter ou annuler restent.
    private var closedNote: some View {
        DrivyActionNote(text: SchoolCourseLearnerView.closedText).accessibilityIdentifier("course-new-use-closed")
    }
    static let closedText = "Inscriptions fermées pour le moment."

    private func primary(_ title: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: DrivySpacing.xs) {
                if model.isSending { ProgressView().tint(DrivyTheme.disabledText).accessibilityHidden(true) }
                Text(title)
            }
        }
        .buttonStyle(DrivyPrimaryButtonStyle())
        .disabled(model.isBusy)
        .accessibilityValue(model.isSending ? "Envoi en cours" : "")
        .accessibilityIdentifier(id)
    }
    private func secondary(_ title: String, id: String, role: ButtonRole? = nil, action: @escaping () -> Void) -> some View {
        Button(title, role: role, action: action)
            .buttonStyle(DrivySecondaryButtonStyle())
            .disabled(model.isBusy)
            .accessibilityIdentifier(id)
    }
}

/// Cours ouverts à l’élève ; les propositions actives en tête, lues à chaque ouverture et au retour dans l’app.
struct SchoolLearnerCoursesView: View {
    @Bindable var model: SchoolLearnerCoursesWorkspace
    @Environment(\.dismiss) private var dismiss
    @State private var opened: SchoolCourseLearnerWorkspace?

    var body: some View {
        NavigationStack {
            List {
                if let message = model.errorMessage {
                    SchoolErrorNotice(message: message, retry: { Task { await model.load() } })
                        .drivyFormRows()
                }
                if !model.offers.isEmpty {
                    Section {
                        ForEach(model.offers) { offer in
                            Button { open(offer.seriesId) } label: {
                                SchoolCourseOfferBanner(offers: [offer], title: model.title(for: offer.seriesId), zone: model.timeZone)
                            }
                            .accessibilityHint("Ouvre le cours")
                        }
                    }
                    .drivyFormRows()
                }
                if !model.activeEnrollments.isEmpty {
                    Section {
                        ForEach(model.activeEnrollments) { enrollment in
                            Button { open(enrollment.seriesId) } label: {
                                VStack(alignment: .leading, spacing: DrivySpacing.xxs) {
                                    Text(model.title(for: enrollment.seriesId) ?? "Cours collectif").font(.body.weight(.semibold))
                                    if let next = model.nextOccurrence(for: enrollment.seriesId) {
                                        Text(SchoolPlanningFormat.interval(next.startsAt, next.endsAt, zone: model.timeZone))
                                            .font(.subheadline).foregroundStyle(DrivyTheme.muted).monospacedDigit()
                                    }
                                    if let tracked = model.tracked.first(where: { $0.seriesId == enrollment.seriesId }) {
                                        Text(SchoolCourseSheetFormat.progress(tracked.requirements))
                                            .font(.subheadline).foregroundStyle(DrivyTheme.muted).monospacedDigit()
                                    }
                                }
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .accessibilityElement(children: .combine)
                            .accessibilityHint("Ouvre ton inscription")
                            .accessibilityIdentifier("learner-course-progress")
                        }
                    } header: { Text("Mes inscriptions").drivyFormSectionHeader() }
                    .drivyFormRows()
                }
                if let progress = model.progress, !progress.completions.isEmpty {
                    Section {
                        ForEach(progress.completions) { completion in
                            if let seriesID = completion.seriesId {
                                Button { open(seriesID) } label: { completionRow(completion) }
                                    .accessibilityHint("Ouvre le cours effectué")
                            } else {
                                completionRow(completion)
                            }
                        }
                    } header: { Text("Cours effectués").drivyFormSectionHeader() }
                    .drivyFormRows()
                }
                if !model.hasLoaded && model.errorMessage == nil {
                    DrivyLoadingState(title: "Chargement…")
                        .drivyFormRows()
                } else if model.hasLoaded && model.availableCourses.isEmpty {
                    Section { Text("Aucun autre cours disponible").foregroundStyle(DrivyTheme.muted) } header: { Text("Disponibles").drivyFormSectionHeader() }
                    .drivyFormRows()
                } else {
                    Section {
                        ForEach(model.availableCourses) { course in
                            Button { open(course.id) } label: { row(course) }
                                .accessibilityHint("Ouvre le cours")
                                .accessibilityIdentifier("learner-course-row")
                        }
                    } header: { Text("Disponibles").drivyFormSectionHeader() }
                    .drivyFormRows()
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .frame(maxWidth: SchoolFormLayout.maxWidth).frame(maxWidth: .infinity)
            .background(DrivyTheme.canvas)
            .navigationTitle("Cours collectifs").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Fermer") { dismiss() } } }
            .task { await model.load() }
            .task(id: model.offers.first?.expiry) { await model.waitForNextOfferExpiry() }
            .refreshable { await model.load() }
            .sheet(item: $opened, onDismiss: { Task { await model.load() } }) { course in
                SchoolCourseLearnerView(model: course)
            }
        }
        .tint(DrivyTheme.accent)
    }

    private func completionRow(_ completion: SchoolCourseProgress.Completion) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: DrivySpacing.s) {
            Image(systemName: "checkmark.seal.fill").foregroundStyle(DrivyTheme.accent).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: DrivySpacing.xxs) {
                Text(completion.typeTitle).font(.body.weight(.semibold))
                if let date = SchoolLesson.date(completion.validatedAt) {
                    Text("Validé le \(SchoolCourseEnrollmentFormat.day(date, zone: model.timeZone))")
                        .font(.subheadline).foregroundStyle(DrivyTheme.muted)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("learner-course-completion")
    }

    private func row(_ course: SchoolCourseSeries) -> some View {
        let first = SchoolLesson.date(course.firstStartsAt)
        let note: String? = model.pending(for: course.id).map(\.title) ?? (model.offer(for: course.id) != nil ? "Place proposée"
            : model.isEnrolled(course.id) ? "Inscrit" : course.remainingSeats == 0 ? "Complet" : nil)
        return VStack(alignment: .leading, spacing: DrivySpacing.xxs) {
            Text(course.title).font(.body.weight(.semibold)).foregroundStyle(DrivyTheme.text)
            if let first {
                Text(SchoolPlanningFormat.instant(first, zone: model.timeZone) + " · " + SchoolCourseEnrollmentFormat.sessions(course.occurrences.count).capitalizedFirst)
                    .font(.subheadline).foregroundStyle(DrivyTheme.muted).monospacedDigit()
            }
            if let note { Text(note).font(.subheadline.weight(.semibold)).foregroundStyle(DrivyTheme.text) }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private func open(_ seriesID: UUID) {
        opened = model.detail(for: seriesID)
    }
}

/// Bandeau des places proposées : visible sans notification, jusqu’à leur échéance. Plusieurs offres se comptent au
/// lieu de se cacher derrière la première (#222) ; `nextCourse` garde le prochain cours quand il n’a pas sa ligne.
struct SchoolCourseOfferBanner: View {
    /// Triées par échéance : la première est la plus proche.
    let offers: [SchoolCourseOffer]
    /// Titre du cours, pour une offre seule.
    let title: String?
    let zone: String
    var nextCourse: String? = nil

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: DrivySpacing.s) {
            Image(systemName: "person.3.fill").foregroundStyle(DrivyTheme.accent).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: DrivySpacing.xxs) {
                Text(offers.count > 1 ? "\(offers.count) places proposées"
                     : title.map { "Place proposée : \($0)" } ?? "Place proposée dans un cours")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(DrivyTheme.text)
                if let expiry = offers.first?.expiry {
                    Text("\(offers.count > 1 ? "La première jusqu’à" : "Jusqu’à") \(SchoolCourseEnrollmentFormat.moment(expiry, zone: zone))")
                        .font(.subheadline).foregroundStyle(DrivyTheme.muted).monospacedDigit()
                }
                if let nextCourse {
                    Text("Prochain cours : \(nextCourse)")
                        .font(.subheadline).foregroundStyle(DrivyTheme.muted).monospacedDigit()
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("course-offer-banner")
    }
}

/// Inscrits et file d’un cours publié, pour le personnel habilité.
struct SchoolCourseRosterSection: View {
    @Bindable var model: SchoolCourseRosterWorkspace
    @State private var presented: Destination?

    private enum Destination: Identifiable {
        case enroll
        case cancel(SchoolCourseRosterEnrollment)
        var id: String {
            switch self { case .enroll: "enroll"; case .cancel(let row): "cancel-\(row.id)" }
        }
    }

    var body: some View {
        Section {
            if let message = model.errorMessage { DrivyFormMessage(text: message, tone: .danger) }
            if let confirmation = model.confirmation { DrivyFormMessage(text: confirmation, tone: .success) }
            if let roster = model.roster {
                if roster.active.isEmpty { Text("Aucun inscrit").foregroundStyle(DrivyTheme.muted) }
                ForEach(roster.active) { row in
                    HStack {
                        Text(row.learnerDisplayName.isEmpty ? "Élève" : row.learnerDisplayName)
                        Spacer(minLength: DrivySpacing.xs)
                        Menu {
                            Button("Annuler l’inscription", role: .destructive) { presented = .cancel(row) }
                        } label: {
                            Image(systemName: "ellipsis")
                                .frame(minWidth: DrivyLayout.tapTarget, minHeight: DrivyLayout.tapTarget)
                        }
                            .disabled(model.isBusy)
                            .accessibilityLabel("Actions pour \(row.learnerDisplayName)")
                    }
                }
                Group {
                    // Offre de l’école sans cours collectifs (#455) : plus d’inscription nouvelle ; annuler reste possible.
                    if model.newUseAllowed {
                        Button { presented = .enroll } label: { Label("Inscrire un élève", systemImage: "person.badge.plus") }
                            .disabled(model.isBusy)
                            .accessibilityIdentifier("course-staff-enroll")
                    } else {
                        DrivyActionNote(text: SchoolCourseLearnerView.closedText).accessibilityIdentifier("course-new-use-closed")
                    }
                }
                    // Une Section est aplatie par Form : présenter depuis une ligne réellement rendue.
                    .sheet(item: $presented) { destination in
                        switch destination {
                        case .enroll: SchoolCourseParticipantPicker(model: model)
                        case .cancel(let row): SchoolCourseCancelEnrollmentSheet(model: model, row: row)
                        }
                    }
            } else if model.isLoading {
                DrivyLoadingState(title: "Chargement…")
            }
        } header: { Text("Inscrits").drivyFormSectionHeader() }
            .drivyFormRows()
            .task { await model.load() }
        if let waitlist = model.roster?.waitlist, !waitlist.isEmpty {
            Section {
                ForEach(waitlist) { entry in
                    LabeledContent("\(entry.position). \(entry.learnerDisplayName.isEmpty ? "Élève" : entry.learnerDisplayName)") {
                        if entry.status == "OFFERED" { Text("Place proposée").font(.subheadline.weight(.semibold)) }
                    }
                }
            } header: { Text("Liste d’attente").drivyFormSectionHeader() }
                .drivyFormRows()
        }
    }
}

/// Entrée de l’élève vers les cours : un bouton de barre et, sans push, le bandeau des places proposées.
struct SchoolLearnerCourseEntry: ViewModifier {
    let client: SchoolCourseClient?
    let schoolID: UUID?
    let timeZone: String
    /// Coffre des demandes de cet appareil (#126) ; absent tant que le compte n'est pas connu.
    var persistence: SchoolCourseIntentPersistence?
    /// Droit de l’école aux cours collectifs, relu par l’espace école (#455).
    var newUseAllowed = true
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var model: SchoolLearnerCoursesWorkspace?
    @State private var presented: SchoolLearnerCoursesWorkspace?
    @State private var offered: SchoolCourseLearnerWorkspace?

    func body(content: Content) -> some View {
        content
            .safeAreaInset(edge: .top, spacing: 0) {
                if let model { header(model) }
            }
            .toolbar {
                if model != nil {
                    ToolbarItem(placement: .primaryAction) {
                        Button { presented = model } label: { Label("Cours collectifs", systemImage: "person.3") }
                            .labelStyle(.titleAndIcon)
                            .accessibilityIdentifier("learner-courses")
                    }
                }
            }
            .task(id: schoolID) { await prepare(); openPendingSeries() }
            .task(id: model?.offers.first?.expiry) { await model?.waitForNextOfferExpiry() }
            .onChange(of: newUseAllowed) { _, allowed in model?.newUseAllowed = allowed }
            // Toucher une notification de cours : sa fiche s’ouvre, relue auprès de l’école (aucun droit déduit de la charge utile).
            .onChange(of: SchoolPushCenter.shared.pendingSeriesID) { _, _ in openPendingSeries() }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active, let model { Task { await model.load() } }
            }
            .sheet(item: $presented, onDismiss: { Task { await model?.load() } }) { courses in
                SchoolLearnerCoursesView(model: courses)
            }
            .sheet(item: $offered, onDismiss: { Task { await model?.load() } }) { course in
                SchoolCourseLearnerView(model: course)
            }
    }

    /// Haut de Leçons (#222) : les places proposées à traiter et, à part, le prochain cours déjà réservé. En très grand
    /// texte, une seule ligne les résume et ouvre la liste des cours, pour ne pas masquer les leçons.
    @ViewBuilder private func header(_ model: SchoolLearnerCoursesWorkspace) -> some View {
        let offers = model.offers
        let enrollment = model.nextEnrollment()
        let nextInterval = enrollment.flatMap { model.nextOccurrence(for: $0.seriesId) }
            .map { SchoolPlanningFormat.interval($0.startsAt, $0.endsAt, zone: model.timeZone) }
        let combined = typeSize.isAccessibilitySize && !offers.isEmpty && nextInterval != nil
        if !offers.isEmpty || nextInterval != nil {
            VStack(spacing: DrivySpacing.xs) {
                if let first = offers.first {
                    // Une seule offre ouvre sa fiche ; plusieurs ouvrent la liste, où chacune a sa ligne.
                    let opensCourse = offers.count == 1 && !combined
                    Button {
                        if opensCourse { offered = model.detail(for: first.seriesId) } else { presented = model }
                    } label: {
                        SchoolCourseOfferBanner(offers: offers, title: model.title(for: first.seriesId), zone: model.timeZone,
                                                nextCourse: combined ? nextInterval : nil)
                            .padding(DrivySpacing.s)
                            .background(DrivyTheme.accentSoft, in: RoundedRectangle(cornerRadius: DrivyRadius.content, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint(opensCourse ? "Ouvre le cours" : "Ouvre les cours collectifs")
                }
                if let enrollment, let nextInterval, !combined {
                    let title = model.title(for: enrollment.seriesId) ?? "Cours collectif"
                    Button { offered = model.detail(for: enrollment.seriesId) } label: {
                        DrivyEntityRow(title: title, meta: nextInterval, leading: .symbol("person.3"), showsChevron: true)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Prochain cours, \(title), \(nextInterval)")
                    .accessibilityIdentifier("learner-next-course")
                }
            }
            .padding(.horizontal, DrivySpacing.m).padding(.vertical, DrivySpacing.xs)
        }
    }

    private func openPendingSeries() {
        guard let model, SchoolPushCenter.shared.pendingSeriesID != nil, presented == nil,
              let seriesID = SchoolPushCenter.shared.consumePendingSeries() else { return }
        offered = model.detail(for: seriesID)
    }

    private func prepare() async {
        guard let client, let schoolID else { model = nil; presented = nil; offered = nil; return }
        if model?.schoolID != schoolID {
            presented = nil; offered = nil
            model = SchoolLearnerCoursesWorkspace(schoolID: schoolID, timeZone: timeZone, client: client, persistence: persistence)
        }
        model?.newUseAllowed = newUseAllowed
        await model?.load()
    }
}

extension View {
    func schoolLearnerCourses(client: SchoolCourseClient?, schoolID: UUID?, timeZone: String, persistence: SchoolCourseIntentPersistence? = nil,
                              newUseAllowed: Bool = true) -> some View {
        modifier(SchoolLearnerCourseEntry(client: client, schoolID: schoolID, timeZone: timeZone, persistence: persistence,
            newUseAllowed: newUseAllowed))
    }
}
