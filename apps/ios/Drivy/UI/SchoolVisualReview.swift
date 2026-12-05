#if DEBUG && targetEnvironment(simulator)
import SwiftUI

/// Actual school screens using an isolated, read-only in-memory transport.
/// No production credentials, persistent school store or network transport is created.
struct SchoolVisualReview: View {
    /// Shell screens routed here directly by DrivyApp, with the real tab bar.
    static let shellScreens: Set<String> = ["home-tabs", "home-to-finish", "agenda", "agenda-month", "agenda-mixed", "agenda-mixed-month", "agenda-courses-error", "agenda-courses-stale", "learners", "learners-boxes-9", "learners-boxes-20", "learners-boxes-refresh", "learner", "dossier", "profile-tab", "learner-home", "learner-progress", "learner-profile", "learner-profile-multi", "live", "live-waiting", "dossier-multi", "dossier-incomplete"]

    let screen: String
    @State private var context: SchoolVisualContext?
    @State private var error: String?
    @Environment(\.dynamicTypeSize) private var systemTextSize

    var body: some View {
        VStack(spacing: 0) {
          Group {
            if SchoolEntryVisualReview.screenNames.contains(screen) {
                SchoolEntryVisualReview(screen: screen)
            } else if SchoolAccountVisualReview.screenNames.contains(screen) {
                SchoolAccountVisualReview(screen: screen)
            } else if SchoolCourseVisualReview.screens.contains(screen) {
                SchoolCourseVisualReview(screen: screen)
            } else if let context {
                switch screen {
                case "gps-choice", "signal", "signal-all", "observations", "capture-preparation", "live", "live-waiting":
                    SchoolFieldVisualReview(screen: screen, context: context)
                case "planning", "start-now", "start-now-gps-disabled", "start-now-gps-permission", "start-now-gps-known", "planning-settings", "invitations", "invitation-create", "invitation-detail", "invitation-feedback", "invitation-success", "lesson-tariff", "lesson-finish", "lesson-modal", "lesson-permit", "lesson-draft", "lesson-draft-error":
                    SchoolOfficeVisualReview(screen: screen, context: context)
                case "lesson", "lesson-planned", "lesson-observations", "lesson-cancelled", "lesson-competencies", "lesson-route",
                     "learner-lesson", "learner-lesson-planned", "lesson-request", "learner-lesson-request", "learner-lesson-refused":
                    NavigationStack {
                        SchoolLessonReportView(client: context.agenda.reportClient, schoolWorkspace: context.workspace,
                            lessonID: SchoolVisualData.reportLessonID(for: screen),
                            learnerName: context.learner.displayName,
                            isNextPlanned: ["learner-lesson-planned", "learner-lesson-request", "learner-lesson-refused"].contains(screen) ? true : nil,
                            outbox: SchoolVisualOutbox())
                    }
                    .environment(\.lessonSummaryInitialTab, SchoolVisualData.summaryTab(for: screen))
                case "learner-permit":
                    NavigationStack { SchoolVisualPermitDetail(context: context) }
                case "invitation-code":
                    NavigationStack {
                        InvitationCodeResultView(issued: SchoolIssuedInvitationCode(invitationID: SchoolVisualData.lessonID,
                            code: "K7QM-4TXR", expiresAt: "2026-10-06T10:00:00Z"), schoolName: "Auto-école du Val-de-Ruz",
                            now: SchoolLesson.date("2026-09-29T10:00:00Z")!)
                            .navigationTitle("Inviter un élève")
                    }
                case "lessons-multi", "lessons-two", "progression-multi":
                    NavigationStack {
                        SchoolVisualTrainingPage(context: context, permitCount: SchoolVisualData.permitCount(for: screen),
                            section: screen == "progression-multi" ? .progress : .lessons)
                            .navigationTitle(screen == "progression-multi" ? "Progression" : "Leçons")
                            .navigationBarTitleDisplayMode(.inline)
                    }
                case "progression":
                    NavigationStack {
                        SchoolTrainingScreen(client: context.client, workspace: context.workspace,
                            learner: context.learner, trainingID: SchoolVisualData.trainingID, section: .progress)
                            .navigationTitle("Progression")
                    }
                case "lessons-history":
                    NavigationStack {
                        SchoolLessonHistoryView(workspace: context.workspace, agendaClient: context.agenda)
                    }
                case "observation-themes":
                    // L’écran de gestion des signalements, lu sur l’école fictive ; ses écritures échouent ici
                    // (transport en lecture seule) et montrent donc le retour à l’état confirmé.
                    NavigationStack {
                        if let preferences = context.agenda.observationPreferencesStore(person: context.workspace.person,
                                                                                         membership: context.workspace.membership) {
                            SchoolObservationThemeSettingsView(store: preferences, isAdministrator: true)
                        }
                    }
                case "profile-tab":
                    SchoolVisualShell(context: context, tab: .profile)
                case "learner-home":
                    SchoolVisualShell(context: context, tab: .lessons)
                case "learner-progress":
                    SchoolVisualShell(context: context, tab: .progress)
                case "learner-profile", "learner-profile-multi":
                    SchoolVisualShell(context: context, tab: .profile)
                case "school-choice":
                    SchoolChooserSheet(workspace: context.workspace, close: {})
                case "no-school":
                    NavigationStack {
                        SchoolWithoutSchoolView(joinSchool: {})
                            .navigationTitle("Drivy")
                    }
                case "replay":
                    SchoolCaptureReplayView(model: context.replay, learnerName: "Trajet synthétique", lessonTimeZone: "Europe/Zurich")
                case "home-tabs", "home-to-finish":
                    SchoolVisualShell(context: context, tab: .session)
                case "agenda", "agenda-month", "agenda-mixed", "agenda-mixed-month", "agenda-courses-error", "agenda-courses-stale":
                    // L’affichage retenu est posé avant l’onglet : « agenda » reste la semaine d’une capture à l’autre.
                    let _ = SchoolAgendaDisplayMode.remember(screen == "agenda-month" || screen == "agenda-mixed-month" ? .month : .week)
                    SchoolVisualShell(context: context, tab: .agenda)
                case "learners", "learners-boxes-9", "learners-boxes-20", "learners-boxes-refresh":
                    SchoolVisualShell(context: context, tab: .learners)
                case "learner", "dossier", "dossier-multi", "dossier-incomplete":
                    SchoolVisualShell(context: context, tab: .learners, learnerID: SchoolVisualData.learnerID)
                default:
                    SchoolTrainingView(client: context.client, workspace: context.workspace,
                        learner: context.learner, trainingID: SchoolVisualData.trainingID)
                }
            } else if let error {
                ContentUnavailableView("Rendu indisponible", systemImage: "exclamationmark.triangle", description: Text(error))
            } else { ProgressView("Préparation du rendu…") }
          }
            // The tab shell shows its real tab bar: no banner over it.
            if !Self.shellScreens.contains(screen) && !SchoolEntryVisualReview.screenNames.contains(screen) {
                Text(screen == "replay" ? "Rendu de contrôle · coordonnées synthétiques" : "Rendu de contrôle · données fictives")
                    .font(.caption2).foregroundStyle(DrivyTheme.muted)
                    .padding(.vertical, 5).frame(maxWidth: .infinity).background(DrivyTheme.surface)
            }
        }
        .environment(\.dynamicTypeSize, ProcessInfo.processInfo.environment["DRIVY_VISUAL_LARGE_TEXT"] == "1" ? .accessibility3 : systemTextSize)
        .environment(\.locale, Locale(identifier: "fr_CH"))
        .tint(DrivyTheme.accent)
        .task {
            guard !SchoolAccountVisualReview.screenNames.contains(screen), !SchoolEntryVisualReview.screenNames.contains(screen),
                  !SchoolCourseVisualReview.screens.contains(screen) else { return }
            guard context == nil else { return }
            do {
                context = try await SchoolVisualData.prepare(learnerRole: ["learner-home", "learner-progress", "learner-profile", "learner-profile-multi", "learner-lesson",
                    "learner-lesson-planned", "learner-lesson-request", "learner-lesson-refused", "learner-permit"].contains(screen),
                    populatedObservations: ["lesson-observations", "lesson-route", "learner-lesson"].contains(screen),
                    permitCount: SchoolVisualData.permitCount(for: screen), agendaScenario: screen)
            }
            catch { self.error = error.localizedDescription }
        }
    }
}

/// The real school shell, with isolated navigation into the welcome fixture.
/// School writes and account actions remain inert.
struct SchoolVisualShell: View {
    let context: SchoolVisualContext
    /// Selected after the list appears, as a tap would, so a compact split view pushes the dossier.
    let learnerID: UUID?
    @State private var selectedTab: SchoolHomeTab
    @State private var showsWelcome = false

    init(context: SchoolVisualContext, tab: SchoolHomeTab, learnerID: UUID? = nil) {
        self.context = context
        self.learnerID = learnerID
        _selectedTab = State(initialValue: tab)
    }

    var body: some View {
        SchoolHomeView(workspace: context.workspace, openAccount: {},
            account: SchoolAccountActions(manageURL: nil, openProfile: {}, openInvitations: {}, openJoinSchool: {}, signOut: {},
                resumeOnboarding: { showsWelcome = true }),
            inviteLearner: {},
            openProfile: { _ in }, makeLearnerProfile: { context.makeLearnerProfile($0) },
            agendaClient: context.agenda, trainingClient: context.client, captureController: nil,
            selectedTab: $selectedTab)
        .sheet(isPresented: $showsWelcome) {
            SchoolAccountVisualReview(screen: "onboarding-staff")
        }
        .task {
            guard let learnerID else { return }
            try? await Task.sleep(for: .milliseconds(500))
            context.workspace.selectLearner(learnerID)
        }
    }
}

@MainActor struct SchoolVisualContext {
    let workspace: SchoolWorkspace
    let client: SchoolTrainingClient
    let profile: SchoolProfileClient
    let agenda: SchoolAgendaClient
    let learner: SchoolLearner
    let replay: SchoolCaptureReplayWorkspace

    func makeLearnerProfile(_ learner: SchoolLearner) -> SchoolProfileWorkspace? {
        guard let person = workspace.person, let membership = workspace.membership,
              membership.schoolId == learner.schoolId else { return nil }
        return SchoolProfileWorkspace(scope: agenda.scope(person: person, membership: membership),
            roles: membership.roles, learnerID: learner.id, isOwnProfile: learner.personId == person.personId,
            api: profile, outbox: SchoolVisualOutbox())
    }
}

@MainActor enum SchoolVisualData {
    nonisolated static let schoolID = identifier(1)
    nonisolated static let personID = identifier(2)
    nonisolated static let membershipID = identifier(3)
    nonisolated static let learnerID = identifier(4)
    nonisolated static let trainingID = identifier(5)
    nonisolated static let offeringID = identifier(6)
    nonisolated static let curriculumID = identifier(7)
    nonisolated static let policyID = identifier(8)
    nonisolated static let lessonID = identifier(9)
    nonisolated static let revisionID = identifier(10)
    nonisolated static let plannedLessonID = identifier(13)
    nonisolated static let captureID = identifier(70)
    nonisolated static let time = "2026-09-24T10:00:00Z"

    static func prepare(learnerRole: Bool = false, populatedObservations: Bool = false,
        permitCount: Int = 1, agendaScenario: String? = nil) async throws -> SchoolVisualContext {
        let baseURL = URL(string: "https://visual.drivy.invalid")!
        // Aucun fichier sur le simulateur : la configuration des signalements reste en mémoire.
        SchoolObservationThemeStores.makeCache = { SchoolVisualThemeCache() }
        // De même pour les préférences du compte, la politique de l’école et la palette figée d’une leçon.
        SchoolObservationPreferencesStores.makeAccountCache = { SchoolVisualAccountCache() }
        SchoolObservationPreferencesStores.makePolicyCache = { SchoolVisualPolicyCache() }
        SchoolLessonSignalOrderStores.make = { _ in SchoolLessonSignalOrderMemoryStore() }
        // Gestes de cours (#126, #128 à #130) : aucun fichier ni clé sur le simulateur.
        SchoolCourseIntentStores.shared = SchoolCourseIntentMemoryStore()
        let fixtures = try responses(learnerRole: learnerRole, populatedObservations: populatedObservations,
            permitCount: permitCount, screen: agendaScenario)
        let transport: any SchoolHTTPTransport
        if let agendaScenario, SchoolAgendaVisualData.screens.contains(agendaScenario) {
            transport = try SchoolAgendaVisualData.transport(overriding: fixtures, scenario: agendaScenario)
        } else if let boxes = agendaScenario, boxes.hasPrefix("learners-boxes-") {
            // Lectures des examens lentes pour tous les écrans des boîtes ; lectures qui changent pour « refresh » seulement.
            transport = SchoolBoxesScriptTransport(base: SchoolVisualTransport(responses: fixtures), scriptsReads: boxes == "learners-boxes-refresh")
        } else {
            transport = SchoolVisualTransport(responses: fixtures)
        }
        let token = SchoolVisualToken()
        let client = SchoolTrainingClient(baseURL: baseURL, tokenSource: token, transport: transport)
        let profile = SchoolProfileClient(baseURL: baseURL, tokenSource: token, transport: transport)
        let agenda = SchoolAgendaClient(baseURL: baseURL, tokenSource: token, transport: transport)
        let workspace = SchoolWorkspace(api: client.reader)
        await workspace.loadAccount()
        guard let person = workspace.person, let membership = workspace.membership, workspace.school != nil else { throw SchoolAPIError.invalidResponse }
        let learner: SchoolLearner = try decode(learnerObject)
        let replay = SchoolCaptureReplayWorkspace(scope: agenda.scope(person: person, membership: membership),
            client: agenda.captureClient, captureID: captureID)
        return SchoolVisualContext(workspace: workspace, client: client, profile: profile, agenda: agenda,
            learner: learner, replay: replay)
    }

    nonisolated static func identifier(_ value: Int) -> UUID {
        UUID(uuidString: "10000000-0000-4000-8000-" + String(format: "%012d", value))!
    }

    /// « dossier-incomplete » : la politique exige date de naissance, adresse et téléphone avant une leçon, et le
    /// dossier de Camille n’en a aucun. Les trois informations manquantes se lisent dans la carte de l’élève.
    private static var incompleteProfile: Bool { ProcessInfo.processInfo.environment["DRIVY_VISUAL_SCREEN"] == "dossier-incomplete" }
    private static let incompleteFields: [SchoolProfileField] = [.birthDate, .postalAddress, .contactPhone]

    private static var learnerObject: [String: Any] {
        let name = ProcessInfo.processInfo.environment["DRIVY_VISUAL_SCREEN"] == "live"
            ? "Camille de la Fontaine des Prés" : "Camille Perret"
        return ["id": learnerID.uuidString, "schoolId": schoolID.uuidString, "personId": identifier(11).uuidString,
         "version": 1, "displayName": name, "contactEmail": "camille@example.invalid",
         "contactPhone": NSNull(), "archivedAt": NSNull(), "profileReadiness": incompleteProfile ? "ACTION_REQUIRED" : "READY"]
    }

    /// Fictional learners shown in lists and in the agenda; only `learnerID` has a dossier.
    private static let otherLearners: [(id: UUID, person: UUID, name: String, readiness: String)] = [
        (identifier(14), identifier(17), "Léa Morel", "MINIMAL"),
        (identifier(15), identifier(18), "Noah Jacot", "READY"),
        (identifier(16), identifier(19), "Inès Dubois", "READY")
    ]

    private static var learnerObjects: [[String: Any]] {
        var objects: [[String: Any]] = [learnerObject]
        for learner in otherLearners {
            let object: [String: Any] = ["id": learner.id.uuidString, "schoolId": schoolID.uuidString,
                "personId": learner.person.uuidString, "version": 1, "displayName": learner.name,
                "contactEmail": NSNull(), "contactPhone": NSNull(), "archivedAt": NSNull(),
                "profileReadiness": learner.readiness]
            objects.append(object)
        }
        return objects
    }

    /// Lessons relative to the capture day (Europe/Zurich), so the agenda and the
    /// map home both show a populated day. Places are fictional labels, never coordinates.
    private static func agendaLessons() -> [[String: Any]] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Zurich") ?? .current
        let today = calendar.startOfDay(for: Date())
        let iso = ISO8601DateFormatter()
        let plan: [(day: Int, hour: Int, minute: Int, minutes: Int, learner: UUID, status: String, place: String)] = [
            (0, 8, 0, 50, learnerID, "COMPLETED", "Gare de Cernier"),
            (0, 10, 30, 50, otherLearners[0].id, "PLANNED", "Place du Marché, Fontainemelon"),
            (0, 14, 0, 75, otherLearners[1].id, "PLANNED", "Collège de la Fontenelle"),
            (0, 16, 30, 50, otherLearners[2].id, "CANCELLED", "Piscine d’Engollon"),
            (1, 9, 0, 50, learnerID, "PLANNED", "Gare de Cernier"),
            (2, 13, 30, 50, otherLearners[0].id, "PLANNED", "Place du Marché, Fontainemelon")
        ]
        var result: [[String: Any]] = []
        for (index, item) in plan.enumerated() {
            guard let day = calendar.date(byAdding: .day, value: item.day, to: today),
                  let start = calendar.date(bySettingHour: item.hour, minute: item.minute, second: 0, of: day) else { continue }
            let end = start.addingTimeInterval(TimeInterval(item.minutes * 60))
            let actualStart: Any
            let actualEnd: Any
            if item.status == "COMPLETED" {
                actualStart = iso.string(from: start)
                actualEnd = iso.string(from: end)
            } else {
                actualStart = NSNull()
                actualEnd = NSNull()
            }
            let object: [String: Any] = ["id": identifier(40 + index).uuidString, "schoolId": schoolID.uuidString, "version": 1,
                "trainingId": trainingID.uuidString, "learnerId": item.learner.uuidString,
                "instructorMembershipId": membershipID.uuidString,
                "plannedStart": iso.string(from: start), "plannedEnd": iso.string(from: end),
                "timeZone": "Europe/Zurich", "meetingPoint": item.place, "status": item.status,
                "priceCentsSnapshot": 9500, "bufferMinutesSnapshot": 10,
                "actualStart": actualStart, "actualEnd": actualEnd, "permitWarning": false,
                "publicationVersion": 0, "currentPublishedRevisionId": NSNull(), "commercialRevisionVersion": 1]
            result.append(object)
        }
        if ProcessInfo.processInfo.environment["DRIVY_VISUAL_SCREEN"] == "home-to-finish" {
            // A started lesson awaiting completion and two upcoming ones, independently of the runner's hour.
            // Only the isolated visual transport receives these synthetic lesson times.
            let now = Date()
            for (index, minutes) in [-90, 45, 150].enumerated() {
                let start = now.addingTimeInterval(TimeInterval(minutes * 60))
                result[index]["plannedStart"] = iso.string(from: start)
                result[index]["plannedEnd"] = iso.string(from: start.addingTimeInterval(50 * 60))
                result[index]["status"] = "PLANNED"
                result[index]["actualStart"] = index == 0 ? iso.string(from: start) as Any : NSNull()
                result[index]["actualEnd"] = NSNull()
            }
        }
        return result
    }

    private static var competencyObjects: [[String: Any]] {
        [
            ("Priorités", "Priorité de droite, signalisation et céder le passage.", "priorites"),
            ("Stationnement", "Choisir les repères et contrôler l’environnement.", "parking"),
            ("Autoroute", "Préparer l’insertion et adapter les distances.", "motorway"),
            ("Adaptation de la vitesse", "Vitesse adaptée aux limites, à la visibilité et au trafic.", "vitesse"),
            ("Anticipation", "Préparer les situations de conduite.", "anticipation"),
            ("Maîtrise du véhicule", "Démarrer, s’arrêter et diriger.", "vehicule"),
            ("Observation et contrôles", "Rétroviseurs et angles morts.", "observation"),
            ("Intersections et giratoires", "Choix de voie, placement et sortie.", "intersections"),
            ("Placement sur la chaussée", "Position dans la voie et les virages.", "placement")
        ].enumerated().map { index, value in
            ["id": identifier(30 + index).uuidString, "schoolId": schoolID.uuidString, "version": 1,
             "curriculumVersionId": curriculumID.uuidString, "key": value.2,
             "label": value.0, "description": value.1, "sortOrder": index]
        }
    }

    /// Deliberately geometric paths around 0° / 0° in the ocean, generated here.
    /// These DEBUG-only coordinates do not represent a learner, road or GPS recording.
    private static func syntheticCapture(_ id: UUID) -> [String: Any] {
        ["id": id.uuidString, "schoolId": schoolID.uuidString, "version": 1,
         "lessonId": lessonID.uuidString, "learnerId": learnerID.uuidString,
         "instructorMembershipId": membershipID.uuidString, "deviceId": identifier(73).uuidString,
         "choiceId": identifier(74).uuidString, "deviceAssessmentId": identifier(75).uuidString,
         "authorizedAt": "2026-09-21T07:00:00Z", "expiresAt": "2026-09-21T10:00:00Z",
         "stoppedAt": "2026-09-21T07:02:20Z", "cutoffAt": "2026-09-21T07:02:20Z",
         "uploadDeadline": "2026-09-22T10:00:00Z", "captureState": "STOPPED",
         "syncState": "SYNCED", "publicationState": "PRIVATE"]
    }

    private static func syntheticTrips() -> [[String: Any]] {
        [captureID, identifier(71), identifier(72)].enumerated().map { index, id in
            var capture = syntheticCapture(id)
            capture["learnerName"] = ["Camille Perret", "Léa Morel", "Noah Jacot"][index]
            capture["instructorName"] = "Julien Rey"
            capture["lessonPlannedStart"] = "2026-09-21T07:00:00Z"
            capture["lessonTimeZone"] = "Europe/Zurich"
            if index == 1 { capture["syncState"] = "PARTIAL" }
            if index == 2 { capture["publicationState"] = "DELETED" }
            return capture
        }
    }

    private static func syntheticReplay() -> [String: Any] {
        let origin = SchoolLesson.date("2026-09-21T07:00:00Z")!
        let iso = ISO8601DateFormatter()
        let segments: [[String: Any]] = (0..<2).map { segmentIndex in
            let points: [[String: Any]] = (0..<7).map { index in
                let seconds = segmentIndex * 80 + index * 10
                return ["sequence": index, "elapsedMs": seconds * 1000,
                    "capturedAt": iso.string(from: origin.addingTimeInterval(Double(seconds))),
                    "latitude": Double(segmentIndex) * 0.004 + Double(index) * 0.0004,
                    "longitude": Double(index) * 0.0007,
                    "accuracyMeters": 5.0]
            }
            return ["segmentId": identifier(76 + segmentIndex).uuidString, "segmentIndex": segmentIndex,
                "points": points, "hasGapBefore": segmentIndex > 0, "qualityLabel": "AVAILABLE",
                "continuesFromPreviousPage": false, "continuesOnNextPage": false]
        }
        let observations: [[String: Any]] = (0..<3).map { index in
            let segment = index == 2 ? 1 : 0
            let sequence = index == 1 ? 5 : 2
            let seconds = segment * 80 + sequence * 10
            var observation: [String: Any] = ["id": identifier(80 + index).uuidString, "schoolId": schoolID.uuidString,
                "version": 1, "lessonId": lessonID.uuidString, "trainingId": trainingID.uuidString,
                "captureId": captureID.uuidString, "segmentId": identifier(76 + segment).uuidString,
                "pointSequence": sequence, "competencyId": identifier(30).uuidString,
                "text": ["Contrôle latéral", "Moment à revoir", "Bonne anticipation"][index],
                "origin": "LIVE", "observedAt": iso.string(from: origin.addingTimeInterval(Double(seconds))),
                "eventKind": index == 1 ? "MARKER" : "QUALIFIED",
                "eventStatus": index == 0 ? "ATTENTION" : "POSITIVE",
                "authorMembershipId": membershipID.uuidString]
            if index == 1 { observation["competencyId"] = NSNull(); observation["eventStatus"] = NSNull() }
            return observation
        }
        return ["captureId": captureID.uuidString, "quality": "SYNCED", "publicationState": "PRIVATE",
            "segments": segments, "observations": observations, "nextCursor": NSNull(),
            "generatedAt": time, "reportRevisionId": NSNull(), "geometrySnapshotId": NSNull()]
    }

    static func responses(learnerRole: Bool = false, populatedObservations: Bool = false,
        permitCount: Int = 1, allSignalThemes: Bool = false, screen: String? = nil) throws -> [String: Data] {
        let null = NSNull()
        let root = "/v1/schools/\(schoolID.uuidString)"
        let roles = ["ADMIN", "INSTRUCTOR"]
        let membership: [String: Any] = ["membershipId": membershipID.uuidString, "schoolId": schoolID.uuidString,
            "schoolName": "Auto-école du Val-de-Ruz", "roles": learnerRole ? ["LEARNER"] : roles, "grants": [], "accessEpoch": 1]
        let person: [String: Any] = ["personId": (learnerRole ? identifier(11) : personID).uuidString, "version": 1,
            "displayName": learnerRole ? "Camille Perret" : "Julien Rey", "locale": "fr-CH", "memberships": [membership]]
        let school: [String: Any] = ["id": schoolID.uuidString, "schoolId": schoolID.uuidString,
            "version": 1, "name": "Auto-école du Val-de-Ruz", "timeZone": "Europe/Zurich", "status": "ACTIVE",
            "contactEmail": "contact@example.invalid", "contactPhone": null, "logoAssetId": null,
            "modules": ["gpsEnabled": ProcessInfo.processInfo.environment["DRIVY_VISUAL_SCREEN"] != "start-now-gps-disabled", "packsEnabled": false, "collectiveCoursesEnabled": false,
                "courseOffersVisibleByDefault": false], "configurationVersion": 1]
        let training: [String: Any] = ["id": trainingID.uuidString, "schoolId": schoolID.uuidString,
            "learnerId": learnerID.uuidString, "offeringId": offeringID.uuidString, "version": 1,
            "categoryCode": "B", "status": "ACTIVE", "startedOn": "2026-09-01", "closedOn": null]
        let offering: [String: Any] = ["id": offeringID.uuidString, "schoolId": schoolID.uuidString,
            "version": 2, "offeringKey": "Conduite accompagnée", "categoryCode": "B",
            "curriculumVersionId": curriculumID.uuidString, "policyVersionId": policyID.uuidString,
            "enabled": true, "defaultDurationMinutes": 50, "defaultPriceCents": 9500]
        var otherOffering = offering
        otherOffering["id"] = identifier(12).uuidString
        otherOffering["offeringKey"] = "Manœuvres et préparation à la circulation"
        otherOffering["defaultDurationMinutes"] = 75
        otherOffering["defaultPriceCents"] = 14000
        otherOffering["enabled"] = false
        let curriculum: [String: Any] = ["id": curriculumID.uuidString, "schoolId": schoolID.uuidString,
            "version": 1, "categoryCode": "B", "revision": 2, "approved": true, "competencies": competencyObjects]
        let policy: [String: Any] = ["id": policyID.uuidString, "schoolId": schoolID.uuidString, "version": 1,
            "categoryCode": "B", "procedureText": "Préparation, conduite et bilan de la leçon.",
            "cancellationPolicyText": "Conditions fictives destinées au contrôle de la mise en page.",
            "sourceUrls": [], "approved": true, "approvedAt": time]
        let member: [String: Any] = ["id": membershipID.uuidString, "schoolId": schoolID.uuidString, "version": 1,
            "personId": personID.uuidString, "displayName": "Julien Rey", "status": "ACTIVE",
            "roles": roles, "grants": [], "accessEpoch": 1]
        let lesson: [String: Any] = ["id": lessonID.uuidString, "schoolId": schoolID.uuidString, "version": 1,
            "trainingId": trainingID.uuidString, "learnerId": learnerID.uuidString,
            "instructorMembershipId": membershipID.uuidString, "plannedStart": "2026-09-21T07:00:00Z",
            "plannedEnd": "2026-09-21T07:50:00Z", "timeZone": "Europe/Zurich", "meetingPoint": "Gare de Cernier",
            "status": "COMPLETED", "priceCentsSnapshot": 9500, "bufferMinutesSnapshot": 10,
            "actualStart": "2026-09-21T07:00:00Z", "actualEnd": "2026-09-21T07:50:00Z",
            "permitWarning": false, "publicationVersion": 1, "currentPublishedRevisionId": revisionID.uuidString,
            "commercialRevisionVersion": 1]
        var nextLesson = lesson
        nextLesson["id"] = identifier(13).uuidString
        nextLesson["plannedStart"] = "2026-09-28T08:00:00Z"
        nextLesson["plannedEnd"] = "2026-09-28T08:50:00Z"
        nextLesson["actualStart"] = null; nextLesson["actualEnd"] = null
        nextLesson["status"] = "PLANNED"
        nextLesson["publicationVersion"] = 0; nextLesson["currentPublishedRevisionId"] = null
        let observation: [String: Any] = ["competencyId": identifier(30).uuidString, "level": "GUIDED",
            "context": "Intersections en zone urbaine, avec rappel des contrôles latéraux."]
        let revision: [String: Any] = ["id": revisionID.uuidString, "schoolId": schoolID.uuidString,
            "lessonId": lessonID.uuidString, "authorMembershipId": membershipID.uuidString, "version": 1,
            "sequence": 1, "publishedAt": "2026-09-21T08:00:00Z",
            "workedOn": "Priorités à droite et choix de la vitesse à l’approche des intersections.",
            "observationText": "Les contrôles sont réguliers. Prendre plus tôt les informations latérales permet de décider sans précipitation.",
            "nextStep": "Reprendre les priorités à droite sur un trajet moins familier, puis travailler le stationnement.",
            "observations": [observation], "attachmentIds": [], "correctionReason": null,
            "capturePublication": null, "textObservations": []]
        let progressItem: [String: Any] = ["competencyId": identifier(30).uuidString, "sourceLessonId": lessonID.uuidString,
            "sourceRevisionId": revisionID.uuidString, "label": "Priorités", "level": "GUIDED",
            "context": "Intersections en zone urbaine", "observedAt": "2026-09-21T07:50:00Z"]
        let progress: [String: Any] = ["trainingId": trainingID.uuidString, "items": [progressItem],
            "unobservedCompetencyIds": [identifier(31).uuidString, identifier(32).uuidString], "computedAt": time]
        let agendaKey = "\(root)/lessons" + SchoolVisualTransport.agendaSuffix
        var objects: [String: Any] = [
            "/v1/me": person, root: school,
            "/v1/me/profile": ["personId": (learnerRole ? identifier(11) : personID).uuidString,
                "displayName": learnerRole ? "Camille Perret" : "Julien Rey", "firstName": learnerRole ? "Camille" : "Julien",
                "lastName": learnerRole ? "Perret" : "Rey", "contactEmail": "camille@example.invalid", "version": 1] as [String: Any],
            "\(root)/planning-defaults": ["id": membershipID.uuidString, "schoolId": schoolID.uuidString,
                "version": 1, "trainingCategoryCode": NSNull(), "serviceProductKey": NSNull()],
            "\(root)/learners": page(learnerObjects), "\(root)/learners/\(learnerID.uuidString)": learnerObject,
            "\(root)/trainings": page([training]), "\(root)/trainings/\(trainingID.uuidString)": training,
            "\(root)/trainings/\(trainingID.uuidString)/progress": progress,
            "\(root)/offerings": page([offering, otherOffering]), "\(root)/curricula": page([curriculum]),
            "\(root)/policy-versions": page([policy]), "\(root)/members": page([member]),
            "\(root)/lessons": page([nextLesson, lesson]),
            "\(root)/course-series": page([]),
            "\(root)/course-catalogue": ["schoolId": schoolID.uuidString, "canManage": false,
                "types": [], "instructors": [], "policy": ["version": 1, "selfCancelHours": 24, "offerResponseMinutes": null]],
            agendaKey: page(agendaLessons()), "\(root)/lessons/\(lessonID.uuidString)": lesson,
            "\(root)/lessons/\(identifier(13).uuidString)": nextLesson,
            "\(root)/report-revisions/\(revisionID.uuidString)": revision,
            "\(root)/lessons/\(lessonID.uuidString)/reports": page([revision])
        ]
        // AP175 and its exact published policy: entirely synthetic, with the same read-only transport.
        let profilePolicyID = identifier(200), profileNoticeID = identifier(201)
        let profileFields: [[String: Any]] = SchoolProfileField.allCases.map { field in
            let required = field.isName || (Self.incompleteProfile && Self.incompleteFields.contains(field))
            return ["field": field.rawValue, "requirement": required ? "REQUIRED" : "OPTIONAL",
             "stage": field.isName ? "JOIN" : (required ? "BEFORE_LESSON" : "OPTIONAL"), "purposeCode": field.purposes[0].rawValue,
             "explanation": "Champ fictif du contrôle de rendu."]
        }
        objects["\(root)/profile-field-policies"] = page([["id": profilePolicyID.uuidString,
            "schoolId": schoolID.uuidString, "version": 1, "status": "PUBLISHED", "effectiveFrom": "2020-01-01T00:00:00Z",
            "fields": profileFields, "noticeVersionId": profileNoticeID.uuidString,
            "approvedByMembershipId": membershipID.uuidString]])
        objects["\(root)/learners/\(learnerID.uuidString)/administrative-profile"] = [
            "id": identifier(202).uuidString, "schoolId": schoolID.uuidString, "version": 1, "learnerId": learnerID.uuidString,
            "firstName": "Camille", "lastName": "Perret", "birthDate": Self.incompleteProfile ? null as Any : "2005-07-12" as Any,
            "postalAddress": Self.incompleteProfile ? null as Any : ["line1": "Rue des Parcs 12", "line2": null, "postalCode": "2053",
                "locality": "Cernier", "countryCode": "CH"] as [String: Any],
            "contactEmail": "camille@example.invalid", "contactPhone": Self.incompleteProfile ? null as Any : "+41 00 000 00 00" as Any,
            "profilePhotoDocumentId": null,
            "updatedAt": time, "enteredByMembershipId": membershipID.uuidString, "entrySource": "STAFF_ASSISTED",
            "policyVersionId": profilePolicyID.uuidString]
        objects["\(root)/learners/\(learnerID.uuidString)/action-readiness"] = ["learnerId": learnerID.uuidString,
            "action": "ENTER", "resourceId": null, "ready": true, "blockers": [] as [Any],
            "policyVersionId": profilePolicyID.uuidString, "computedAt": time]
        // Ce qui manque pour planifier, lu par le dossier : rien, sauf pour « dossier-incomplete ».
        let planningBlockers: [[String: Any]] = (Self.incompleteProfile ? Self.incompleteFields : []).map { field in
            ["code": "PROFILE_ACTION_REQUIRED", "message": "Complétez ce champ pour l’étape concernée.", "field": field.rawValue,
             "purpose": "Champ fictif du contrôle de rendu.", "resourceId": null, "destinationKey": "PROFILE"]
        }
        objects["\(root)/learners/\(learnerID.uuidString)/action-readiness" + SchoolVisualTransport.actionSuffix("PLAN_LESSON")] = [
            "learnerId": learnerID.uuidString, "action": "PLAN_LESSON", "resourceId": null, "ready": planningBlockers.isEmpty,
            "blockers": planningBlockers, "policyVersionId": profilePolicyID.uuidString, "computedAt": time]
        objects["\(root)/data-policy"] = ["id": identifier(203).uuidString, "schoolId": schoolID.uuidString,
            "version": 1, "status": "APPROVED", "noticeVersionId": profileNoticeID.uuidString,
            "noticeText": "Notice fictive du contrôle de rendu du dossier.",
            "retentionText": "Aucune donnée réelle n’est utilisée dans ce contrôle.", "contactEmail": "contact@example.invalid",
            "approvedAt": time, "approvedByMembershipId": membershipID.uuidString]
        objects["\(root)/recording-notice"] = ["noticeVersionId": identifier(91).uuidString,
            "noticeText": "Document de contrôle : le trajet sert à revoir la leçon avec l’élève et son moniteur. Les positions ne sont pas publiques.",
            "retentionText": "Document de contrôle : la durée de conservation et les modalités d’effacement sont fixées par l’école.",
            "contactEmail": "contact@example.invalid", "approvedAt": time]
        objects["\(root)/learners/\(learnerID.uuidString)/recording-choice"] = ["id": identifier(92).uuidString,
            "schoolId": schoolID.uuidString, "version": 1, "learnerId": learnerID.uuidString, "lessonId": null,
            "status": ProcessInfo.processInfo.environment["DRIVY_VISUAL_SCREEN"] == "start-now-gps-known" ? "ALLOWED" : "UNKNOWN", "noticeVersionId": identifier(91).uuidString, "recordedBy": membershipID.uuidString,
            "recordedAt": time, "source": "RECORDED_VERBAL"]
        objects["\(root)/captures"] = page(syntheticTrips())
        objects["\(root)/captures/\(captureID.uuidString)"] = syntheticCapture(captureID)
        objects["\(root)/captures/\(captureID.uuidString)/replay"] = syntheticReplay()
        var draft = revision
        draft["id"] = identifier(60).uuidString
        draft["basePublicationVersion"] = 1
        draft["geoObservationIds"] = [] as [Any]
        objects["\(root)/lessons/\(lessonID.uuidString)/report-drafts"] = page([draft])
        objects["\(root)/lessons/\(lessonID.uuidString)/sharing"] = ["lessonId": lessonID.uuidString,
            "schoolId": schoolID.uuidString, "version": 1, "reportPrivate": false, "captureHidden": false,
            "privateObservationIds": [] as [Any]]
        objects["\(root)/lessons/\(lessonID.uuidString)/account"] = ["id": identifier(64).uuidString,
            "ownerId": lessonID.uuidString, "ownerType": "LESSON", "lessonId": lessonID.uuidString, "version": 1,
            "currency": "CHF", "plannedPriceCents": 9500, "chargeCents": 9500, "netReceivedCents": 0,
            "balanceCents": 9500, "charges": [] as [Any]]
        objects["\(root)/trainings/\(trainingID.uuidString)/wish"] = ["id": identifier(61).uuidString,
            "schoolId": schoolID.uuidString, "trainingId": trainingID.uuidString, "version": 1, "lessonId": null,
            "text": "Revoir les priorités à droite."]
        for id in [lessonID, plannedLessonID] {
            objects["\(root)/lessons/\(id.uuidString)/preparation"] = ["id": identifier(id == lessonID ? 62 : 63).uuidString,
                "schoolId": schoolID.uuidString, "lessonId": id.uuidString, "version": 1,
                "goals": [["label": "Anticiper les intersections", "competencyId": identifier(30).uuidString, "context": null]],
                "administrativeCheckNote": null, "plannedWaypoints": [] as [Any]]
            let observations: [[String: Any]] = populatedObservations ? (0..<3).map { index in
                ["id": identifier(110 + index).uuidString, "schoolId": schoolID.uuidString, "version": 1,
                 "lessonId": id.uuidString, "trainingId": trainingID.uuidString,
                 "captureId": null, "segmentId": null, "pointSequence": null,
                 "competencyId": identifier(30 + index).uuidString,
                 "text": ["Priorité à droite · regard tardif", "Stationnement · contrôle de l’angle mort", "Insertion · bonne anticipation"][index],
                 "origin": "LIVE", "observedAt": "\(id == lessonID ? "2026-09-21T07" : "2026-09-28T08"):\(10 + index * 10):00Z",
                 "eventKind": "QUALIFIED", "eventStatus": ["TO_REWORK", "ATTENTION", "POSITIVE"][index],
                 "authorMembershipId": membershipID.uuidString]
            } : []
            objects["\(root)/lessons/\(id.uuidString)/geo-observations"] = page(observations)
            objects["\(root)/lessons/\(id.uuidString)/captures"] = ["items": [] as [Any]]
        }
        objects["\(root)/lessons/\(lessonID.uuidString)/captures"] = ["items": [syntheticCapture(captureID)]]
        objects["\(root)/lessons/\(plannedLessonID.uuidString)/reports"] = page([])
        // Signalements de l’école fictive : la configuration d’origine du catalogue embarqué, réglable par ce compte,
        // ou tout le catalogue affiché (écran `signal-all` : la grille dépasse neuf tuiles et défile).
        // Un élève ne la lit pas : l’école la lui refuserait.
        if !learnerRole {
            var catalog = SchoolObservationThemeCatalog.embedded
            if allSignalThemes { for index in catalog.indices { catalog[index].visible = true } }
            let themes = SchoolObservationThemeSettings(id: schoolID, schoolId: schoolID, version: 1, canManage: true,
                themes: catalog)
            objects["\(root)/observation-themes"] = try JSONSerialization.jsonObject(with: JSONEncoder().encode(themes))
            // Préférences du moniteur fictif : jamais réglées (ordre et affichage de l’école, version 1, mode manuel,
            // école qui laisse chacun régler). Régler quoi que ce soit échoue ici (transport en lecture seule) et
            // revient à cet état.
            let preferenceThemes: [[String: Any]] = catalog.map { theme in
                ["key": theme.key, "title": theme.title, "competencyKeys": [String](), "defaultVisible": theme.defaultVisible,
                 "defaultPosition": theme.defaultPosition, "visible": theme.visible, "schoolVisible": theme.visible,
                 "visibilityEditable": true]
            }
            let preferences: [String: Any] = ["id": personID.uuidString, "schoolId": schoolID.uuidString, "version": 1,
                "personalizationAllowed": true, "orderCustomized": false, "visibilityCustomized": false,
                "mode": SchoolObservationRankingMode.manual.rawValue, "themes": preferenceThemes,
                "palette": catalog.filter(\.visible).map(\.key), "rankedOn": null,
                "learning": ["generation": 0, "since": null] as [String: Any], "adoption": null]
            objects["\(root)/observation-preferences"] = preferences
        }
        // Fiche d’une leçon annulée (clés nouvelles : aucun écran existant n’en dépend).
        objects.merge(cancelledLessonObjects()) { _, new in new }
        // Examens (#54) et demandes de l’élève (#52) : lus par la fiche de la leçon, la formation et la liste d’élèves.
        objects.merge(examsAndRequestsObjects(root: root, learnerRole: learnerRole, screen: screen)) { _, new in new }
        // Élève à deux ou trois permis : remplace la formation, l’offre, le référentiel et les leçons du dossier.
        if permitCount > 1 {
            objects.merge(permitObjects(count: permitCount, training: training, offerings: [offering, otherOffering],
                curricula: [curriculum], lessons: [nextLesson, lesson])) { _, new in new }
        }
        return try objects.mapValues { object in
            try JSONSerialization.data(withJSONObject: ["data": object, "requestId": identifier(99).uuidString, "serverTime": time])
        }
    }

    private static func page(_ items: [[String: Any]]) -> [String: Any] { ["items": items, "nextCursor": NSNull()] }
    private static func decode<Value: Decodable>(_ object: Any) throws -> Value {
        try JSONDecoder().decode(Value.self, from: JSONSerialization.data(withJSONObject: object))
    }
}

struct SchoolVisualTransport: SchoolHTTPTransport {
    /// Agenda reads (`from`/`to` window) get day-relative lessons; dossier reads keep the fixed history.
    static let agendaSuffix = "?agenda-window"
    /// Une readiness par action (`ENTER` à l’entrée du profil, `PLAN_LESSON` pour le dossier) ; sans réponse propre,
    /// celle du chemin seul.
    static func actionSuffix(_ action: String) -> String { "?action=" + action }
    let responses: [String: Data]
    func send(_ request: URLRequest) async throws -> SchoolHTTPResponse {
        guard let url = request.url, url.host == "visual.drivy.invalid", (request.httpMethod ?? "GET") == "GET"
        else { throw SchoolAPIError.invalidResponse }
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let window = url.lastPathComponent == "lessons" && query.contains { $0.name == "from" || $0.name == "to" }
        let action = url.lastPathComponent == "action-readiness" ? query.first(where: { $0.name == "action" })?.value : nil
        // Examens (#54) : un même chemin, deux listes selon le filtre demandé.
        let examFilter = url.lastPathComponent == "exams" ? query.first(where: { $0.name == "filter" })?.value : nil
        guard var bytes = (window ? responses[url.path + Self.agendaSuffix] : nil)
                ?? examFilter.flatMap({ responses[url.path + "?filter=" + $0] })
                ?? action.flatMap({ responses[url.path + Self.actionSuffix($0)] }) ?? responses[url.path]
        else { throw SchoolAPIError.invalidResponse }
        if window { bytes = try filteredAgenda(bytes, query: query) }
        else if url.lastPathComponent == "lessons", let trainingID = query.first(where: { $0.name == "trainingId" })?.value {
            bytes = try filteredLessons(bytes, trainingID: trainingID)
        }
        return SchoolHTTPResponse(data: bytes, status: 200, url: url, contentType: "application/json")
    }

    /// Comme l’école, la lecture par formation ne renvoie que les leçons de cette formation. Une leçon qui ne
    /// nomme aucune formation reste, et la réponse d’origine est rendue telle quelle quand rien n’est écarté.
    private func filteredLessons(_ bytes: Data, trainingID: String) throws -> Data {
        guard var envelope = try JSONSerialization.jsonObject(with: bytes) as? [String: Any],
              var page = envelope["data"] as? [String: Any], let lessons = page["items"] as? [[String: Any]]
        else { throw SchoolAPIError.invalidResponse }
        let wanted = trainingID.lowercased()
        let kept = lessons.filter { lesson in
            guard let value = lesson["trainingId"] as? String else { return true }
            return value.lowercased() == wanted
        }
        guard kept.count != lessons.count else { return bytes }
        page["items"] = kept
        envelope["data"] = page
        return try JSONSerialization.data(withJSONObject: envelope)
    }

    private func filteredAgenda(_ bytes: Data, query: [URLQueryItem]) throws -> Data {
        func boundary(_ name: String) throws -> Date? {
            guard let item = query.first(where: { $0.name == name }) else { return nil }
            guard let value = item.value, let date = SchoolLesson.date(value) else { throw SchoolAPIError.invalidResponse }
            return date
        }
        let from = try boundary("from"), to = try boundary("to")
        if let from, let to, to <= from { throw SchoolAPIError.invalidResponse }
        guard var envelope = try JSONSerialization.jsonObject(with: bytes) as? [String: Any],
              var page = envelope["data"] as? [String: Any], let lessons = page["items"] as? [[String: Any]]
        else { throw SchoolAPIError.invalidResponse }
        page["items"] = try lessons.filter { lesson in
            guard let startValue = lesson["plannedStart"] as? String, let start = SchoolLesson.date(startValue),
                  let endValue = lesson["plannedEnd"] as? String, let end = SchoolLesson.date(endValue)
            else { throw SchoolAPIError.invalidResponse }
            // Same strict overlap as GET /lessons: include crossings, exclude touching bounds.
            return (from.map { end > $0 } ?? true) && (to.map { start < $0 } ?? true)
        }
        envelope["data"] = page
        return try JSONSerialization.data(withJSONObject: envelope)
    }
}

@MainActor final class SchoolVisualToken: AccessTokenSource {
    func accessToken() async throws -> String { "visual-fixture-only" }
}

/// Copie locale des signalements pour les rendus de contrôle : rien n’est lu ni écrit sur le simulateur.
@MainActor final class SchoolVisualThemeCache: SchoolObservationThemeCache {
    func read(scope: SchoolCommandScope) -> SchoolObservationThemeConfiguration? { nil }
    func write(_ configuration: SchoolObservationThemeConfiguration, scope: SchoolCommandScope) { }
}

/// Copies locales des préférences pour les rendus de contrôle : rien n’est lu ni écrit sur le simulateur.
@MainActor final class SchoolVisualAccountCache: SchoolObservationAccountCache {
    func read(scope: SchoolCommandScope) -> SchoolObservationAccountSnapshot? { nil }
    func write(_ snapshot: SchoolObservationAccountSnapshot, scope: SchoolCommandScope) { }
    func remove(scope: SchoolCommandScope) { }
}

@MainActor final class SchoolVisualPolicyCache: SchoolObservationPolicyCache {
    func read(scope: SchoolCommandScope) -> SchoolObservationPolicySnapshot? { nil }
    func write(_ snapshot: SchoolObservationPolicySnapshot, scope: SchoolCommandScope) { }
    func remove(scope: SchoolCommandScope) { }
}

@MainActor final class SchoolVisualOutbox: SchoolCommandOutbox {
    func pending(for scope: SchoolCommandScope) throws -> PendingSchoolCommand? { nil }
    func save(_ command: PendingSchoolCommand) throws { throw SchoolConfigurationFailure.storage }
    func remove(_ command: PendingSchoolCommand) throws { throw SchoolConfigurationFailure.storage }
}

#endif
