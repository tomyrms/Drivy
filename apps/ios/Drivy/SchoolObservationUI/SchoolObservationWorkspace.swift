import Foundation
import Observation

/// Le contexte est capturé au geste, jamais à la validation du formulaire.
struct SchoolObservationEditor: Identifiable {
    let id = UUID()
    let original: SchoolObservation?
    let observedAt: String?
    let origin: String
    let draftID: UUID?
    let marker: Bool
}

@MainActor @Observable final class SchoolObservationWorkspace: Identifiable {
    let id = UUID()
    let scope: SchoolCommandScope
    let lessonID: UUID
    private(set) var lesson: SchoolLesson?
    private(set) var learnerName = ""
    private(set) var observations: [SchoolObservation] = []
    private(set) var competencies: [SchoolCatalogCompetency] = []
    /// Thèmes de « Signaler » que l’école liste, masqués compris : un signalement se qualifie par l’un d’eux (#56).
    var themes: [SchoolObservationTheme] {
        let configuration = themeStore.configuration
        return configuration.themes.filter { !configuration.unlisted.contains($0.key) }
    }
    private(set) var draft: SchoolReportDraft?
    private(set) var pending: PendingSchoolCommand?
    /// Commande conservée qui refuserait un nouveau signalement ici, lue avec la règle exacte de la file (#106) :
    /// une autre leçon ou une invitation ne la ferment plus, une écriture de la même leçon ou de l'école si.
    private(set) var blockingCommand: PendingSchoolCommand?
    private(set) var isLoading = false
    private(set) var isBusy = false
    private(set) var loaded = false
    /// Premier envoi d’une demande, juste après le geste : bref, il ne se présente pas comme une demande à vérifier.
    private(set) var isFirstSend = false
    private(set) var accessRevoked = false
    private(set) var errorMessage: String?
    private(set) var competenciesMessage: String?
    private(set) var draftMessage: String?
    private(set) var confirmation: String?
    @ObservationIgnored private let client: SchoolObservationClient
    @ObservationIgnored private let outbox: any SchoolCommandOutbox
    @ObservationIgnored private var generation = UUID()
    @ObservationIgnored private var storageAccessible = false
    /// Enregistreur du dernier « Signaler » ouvert depuis cet écran.
    @ObservationIgnored private var live: SchoolLiveObservationRecorder?
    @ObservationIgnored private let themeStore: SchoolObservationThemeStore
    /// Corrections et retraits en cours d'envoi, une demande par observation (#112) : indépendantes les unes des autres.
    private(set) var corrections: [SchoolObservationCorrection] = []
    /// Refus de l'école, dit sur la ligne de l'observation concernée jusqu'à la prochaine demande.
    private(set) var correctionNotices: [UUID: String] = [:]
    @ObservationIgnored private let correctionStore: any SchoolObservationCorrectionStoring
    @ObservationIgnored private var correctionsRunning: Set<UUID> = []
    @ObservationIgnored private var didRestoreCorrections = false
    /// Ne change qu'à la révocation des accès : une relecture de la leçon n'interrompt pas une demande qui part.
    @ObservationIgnored private var correctionEpoch = UUID()

    init(scope: SchoolCommandScope, lessonID: UUID, client: SchoolObservationClient,
         outbox: any SchoolCommandOutbox = EncryptedSchoolCommandOutbox(),
         correctionStore: any SchoolObservationCorrectionStoring = SchoolObservationCorrectionStores.shared) {
        self.scope = scope; self.lessonID = lessonID; self.client = client; self.outbox = outbox
        self.correctionStore = correctionStore
        themeStore = SchoolObservationThemeStores.store(for: scope, client: client.themeClient)
    }

    /// Corriger ou retirer ne dépend ni de la relecture ni d'une autre demande en cours : seule la leçon et ses accès comptent.
    var canCorrect: Bool {
        loaded && !accessRevoked && storageAccessible && ["PLANNED", "COMPLETED"].contains(lesson?.status ?? "")
    }
    func correction(for observationID: UUID) -> SchoolObservationCorrection? { corrections.first { $0.observationID == observationID } }
    /// La liste telle que les demandes en cours la montreront ; la ligne dit qu'elles ne sont pas confirmées.
    var displayedObservations: [SchoolObservation] {
        observations.map { observation in correction(for: observation.id)?.projecting(observation) ?? observation }
    }

    var canMutate: Bool {
        loaded && !isLoading && !isBusy && !accessRevoked && storageAccessible && blockingCommand == nil
            && ["PLANNED", "COMPLETED"].contains(lesson?.status ?? "")
    }
    var canAdd: Bool {
        // Porte stricte d'écriture : aucune commande de cette leçon ne doit être en cours, y compris l'envoi bref d'un
        // signalement posé ici. `acceptsAdd` garde sa tolérance de présentation pendant cet envoi (`liveSendInFlight`),
        // mais un ajout n'est jamais offert comme possible alors que sa demande n'est pas encore résolue.
        guard canMutate, pending == nil, let lesson, observations.count < 100 else { return false }
        return lesson.status == "PLANNED" || (lesson.status == "COMPLETED" && draft?.basePublicationVersion == lesson.publicationVersion)
    }
    /// Signalements posés depuis cet écran dont la file est en cours d’envoi : ils ne se présentent pas comme une
    /// demande à vérifier (#112).
    private var liveSendInFlight: Bool { live?.isSettlingGesture == true || (live?.isSending == true && live?.owns(pending) == true) }
    /// Demande restée en attente, sans envoi en cours : elle seule se montre et ferme les modifications.
    var pendingAwaitsReview: Bool { pending != nil && !(isBusy && isFirstSend) && !liveSendInFlight }
    /// Ce que l’écran présente. Une relecture ou un envoi bref laissent en place la liste, ses menus et la barre
    /// d’action ; l’écriture elle-même reste gardée par `canMutate`.
    var acceptsChanges: Bool {
        loaded && !accessRevoked && storageAccessible && !pendingAwaitsReview
            && ["PLANNED", "COMPLETED"].contains(lesson?.status ?? "")
    }
    var acceptsAdd: Bool {
        guard acceptsChanges, let lesson, observations.count < 100 else { return false }
        return lesson.status == "PLANNED" || (lesson.status == "COMPLETED" && draft?.basePublicationVersion == lesson.publicationVersion)
    }
    var canRetry: Bool {
        guard let pending else { return false }
        return !accessRevoked && !isBusy && !isLoading && pending.scope == scope
            && pending.kind.isObservation && pending.routeResourceID == lessonID
    }
    var pendingBelongsHere: Bool { pending?.kind.isObservation == true && pending?.routeResourceID == lessonID }
    /// Demande que l’école a déclaré ne pas connaître : rien n’a été enregistré, elle peut être renvoyée ou abandonnée.
    private(set) var absentPendingID: UUID?
    var pendingAbsent: Bool { pending != nil && pending?.id == absentPendingID }
    var pendingText: String {
        guard let pending, pendingBelongsHere else {
            guard let pending else { return "" }
            return "\(pending.waitingMessage(absent: false)) Ouvre la fiche de la leçon pour la vérifier."
        }
        if pending.observationUndoOperationID != nil { return "Annulation du signalement en attente. La création sera vérifiée avant son retrait." }
        if pending.kind == .removeObservation,
           let body = try? JSONDecoder().decode(SchoolRemoveObservationBody.self, from: pending.body) { return "Retrait demandé\n\nMotif : \(body.reason)" }
        guard let body = try? JSONDecoder().decode(SchoolObservationBody.self, from: pending.body) else { return "Demande conservée. Son résultat reste à vérifier." }
        let kind = body.origin == "REVIEW" ? "Note de relecture" : (body.eventKind == "MARKER" ? "Repère" : "Signalement")
        var details = [kind]
        if let time = timeLabel(body.observedAt) { details.append(time) }
        if let title = themeTitle(body.themeKey) { details.append(title) }
        if let label = competencyLabel(body.competencyId) { details.append(label) }
        if let status = body.eventStatus.flatMap(SchoolObservationStatus.init(rawValue:)) { details.append(status.label) }
        details.append(body.captureId == nil ? "Sans position GPS" : "Position déjà enregistrée, conservée sans modification")
        details.append(body.text)
        return details.joined(separator: "\n\n")
    }

    func begin(marker: Bool) -> SchoolObservationEditor? {
        // Date() est prise avant tout réseau ou présentation de feuille.
        let instant = Date()
        // Une relecture n’empêche pas d’ouvrir la saisie : l’enregistrement reste gardé par `canMutate`.
        guard acceptsAdd, !isBusy, let lesson, !marker || lesson.status == "PLANNED" else { return nil }
        if lesson.status == "PLANNED" {
            let formatter = ISO8601DateFormatter(); formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            return .init(original: nil, observedAt: formatter.string(from: instant), origin: "LIVE", draftID: nil, marker: marker)
        }
        return .init(original: nil, observedAt: nil, origin: "REVIEW", draftID: draft?.id, marker: false)
    }
    func edit(_ observation: SchoolObservation) -> SchoolObservationEditor? {
        guard acceptsChanges, correction(for: observation.id) == nil,
              observations.contains(where: { $0.id == observation.id && $0.version == observation.version }) else { return nil }
        return .init(original: observation, observedAt: observation.observedAt, origin: observation.origin ?? "REVIEW",
                     draftID: observation.draftId, marker: observation.isMarker)
    }
    func competencyLabel(_ id: UUID?) -> String? {
        guard let id else { return nil }
        return competencies.first(where: { $0.id == id })?.displayLabel ?? "Compétence du référentiel"
    }
    func themeTitle(_ key: String?) -> String? {
        guard let key else { return nil }
        return SchoolObservationThemeCatalog.embedded.first { $0.key == key }?.title
    }
    func liveRecorder() -> SchoolLiveObservationRecorder? {
        guard acceptsAdd, !isBusy, lesson?.status == "PLANNED" else { return nil }
        // La file de cet écran part encore : le même enregistreur ouvre la palette et place le geste suivant à sa
        // suite, comme pendant le trajet. Un nouvel enregistreur lirait cette demande comme un blocage.
        if let live, live.acceptsSignal, live.isSending || live.owns(pending) { return live }
        let recorder = SchoolLiveObservationRecorder(scope: scope, lessonID: lessonID, client: client,
            themeStore: SchoolObservationThemeStores.store(for: scope, client: client.themeClient),
            preferencesStore: SchoolObservationPreferencesStores.store(for: scope, client: client.preferencesClient),
            signalOrders: SchoolLessonSignalOrderStores.make(scope), outbox: outbox,
            onSettlement: { [weak self] in
                guard let self, !self.accessRevoked else { return }
                // onDismiss peut avoir fini sa lecture avant la réponse d’envoi. Cette lecture
                // crée une nouvelle génération ; aucune réponse antérieure ne peut la remplacer.
                await self.load()
            })
        live = recorder
        return recorder
    }
    func timeLabel(_ value: String?) -> String? {
        guard let value, let date = SchoolLesson.date(value) else { return nil }
        let zone = TimeZone(identifier: lesson?.timeZone ?? "Europe/Zurich") ?? .current
        return SchoolDateCache.shared.string(from: date, zone: zone, date: .medium, time: .medium)
    }
    func invalidate() {
        generation = UUID(); accessRevoked = true; loaded = false; isLoading = false; isBusy = false
        lesson = nil; learnerName = ""; observations = []; competencies = []; draft = nil; pending = nil
        blockingCommand = nil
        storageAccessible = false; confirmation = nil; competenciesMessage = nil; draftMessage = nil
        isFirstSend = false; live = nil; absentPendingID = nil
        // Les demandes restent dans le coffre : seule la lecture s'arrête, jamais le geste conservé.
        corrections = []; correctionNotices = [:]; correctionEpoch = UUID()
    }

    func load() async {
        guard !accessRevoked, !isBusy else { return }
        restoreCorrections()
        generation = UUID(); let request = generation
        // Une relecture garde la liste, ses messages et sa barre d’action : `loaded` ne retombe qu’après un échec.
        isLoading = true; errorMessage = nil
        do {
            // Deux notions distinctes (#106) : la barrière des écritures est la règle exacte de la file pour
            // CREATE_GEO_OBSERVATION ; `pending` reste la demande de cette leçon à vérifier, affichée et reprise.
            pending = try storedPending()
            blockingCommand = try outbox.pending(for: scope, refusing: .createObservation, routeResourceID: lessonID)
            storageAccessible = true
        } catch { storageAccessible = false; errorMessage = SchoolConfigurationFailure.storage.localizedDescription }
        if pending?.id != absentPendingID { absentPendingID = nil }
        do {
            let current = try await authorizedLesson()
            let learner = try await client.reader.learner(schoolID: scope.schoolID, id: current.learnerId)
            let values = try await client.observations(scope: scope, lessonID: lessonID, trainingID: current.trainingId)
            guard valid(request) else { return }
            lesson = current; learnerName = learner.displayName; observations = values
            // Le catalogue des signalements se relit à part : son échec garde la dernière copie confirmée.
            Task { await themeStore.refresh() }
            // Le référentiel et le brouillon ne conditionnent pas la lecture de la liste privée.
            do {
                let values = try await client.competencies(scope: scope, trainingID: current.trainingId)
                guard valid(request) else { return }
                competencies = values; competenciesMessage = nil
            }
            catch {
                guard valid(request) else { return }
                if isRevoked(error) { throw error }
                competencies = []; competenciesMessage = current.status == "COMPLETED" ? "Le référentiel est indisponible. La note reste possible sans compétence." : nil
            }
            guard valid(request) else { return }
            // Le brouillon connu reste en place pendant sa relecture : la barre d’action ne disparaît pas entre-temps.
            if current.status == "COMPLETED" {
                do {
                    let values = try await client.agenda.reportClient.drafts(schoolID: scope.schoolID, lessonID: lessonID)
                    guard valid(request) else { return }
                    guard values.count <= 1, values.allSatisfy({ $0.authorMembershipId == scope.membershipID }) else { throw SchoolObservationFailure.invalidResponse }
                    draft = values.first; draftMessage = nil
                } catch {
                    guard valid(request) else { return }
                    if isRevoked(error) { throw error }
                    draft = nil
                    draftMessage = "La saisie des observations privées n’a pas pu être relue. Les observations enregistrées restent consultables."
                }
            } else {
                draft = nil; draftMessage = nil
            }
            guard valid(request) else { return }
            isLoading = false; loaded = true
        } catch {
            guard valid(request) else { return }
            // Relecture échouée : l’état de l’école n’est plus connu, les modifications attendent une relecture réussie.
            isLoading = false; loaded = false; competenciesMessage = nil; draftMessage = nil; fail(error)
        }
    }

    /// `themeKey` qualifie un signalement pendant la leçon ; `competencyID` n’est choisi que pour une note de relecture. Une
    /// compétence déjà portée par un ancien signalement est conservée telle quelle, jamais attribuée par supposition.
    func save(_ editor: SchoolObservationEditor, text: String, marker: Bool, competencyID: UUID?, themeKey: String? = nil,
              status: SchoolObservationStatus?) async -> Bool {
        guard editor.original == nil ? canMutate : canCorrect else { return false }
        if let original = editor.original, correction(for: original.id) != nil { return false }
        if editor.original == nil, !canAdd { return false }
        let competency = marker ? nil : competencyID
        if let competency, !competencies.contains(where: { $0.id == competency }), competency != editor.original?.competencyId { return false }
        let theme = marker ? nil : themeKey
        if let theme, !themes.contains(where: { $0.key == theme }), theme != editor.original?.themeKey { return false }
        let savedText: String
        if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { savedText = text }
        else if editor.origin == "LIVE", marker { savedText = "Moment à revoir" }
        else if editor.origin == "LIVE", let title = themeTitle(theme) { savedText = title }
        else if editor.origin == "LIVE", let label = competencies.first(where: { $0.id == competency })?.label { savedText = label }
        else { return false }
        let operation = UUID()
        let body = SchoolObservationBody(operationId: operation, draftId: editor.draftID,
            captureId: editor.original?.captureId, segmentId: editor.original?.segmentId,
            pointSequence: editor.original?.pointSequence, competencyId: competency, text: savedText,
            origin: editor.origin, observedAt: editor.observedAt,
            eventKind: editor.origin == "LIVE" ? (marker ? "MARKER" : "QUALIFIED") : editor.original?.eventKind,
            eventStatus: marker ? nil : status?.rawValue, themeKey: theme)
        guard body.isValid else { return false }
        // Une correction part sans retenir l'écran : écrite dans le coffre, elle revient « en cours » sur sa ligne.
        if let original = editor.original {
            return enqueueCorrection(body, operation: operation, kind: .updateObservation, observation: original)
        }
        return await submit(body, operation: operation, kind: .createObservation, resourceID: nil, version: 0)
    }
    func remove(_ observation: SchoolObservation, reason: String) async -> Bool {
        guard canCorrect, correction(for: observation.id) == nil else { return false }
        let operation = UUID()
        let body = SchoolRemoveObservationBody(operationId: operation, reason: reason)
        guard body.isValid else { return false }
        return enqueueCorrection(body, operation: operation, kind: .removeObservation, observation: observation)
    }

    // MARK: Corrections et retraits (#112)

    /// Écrit la demande dans le coffre avant tout envoi, puis la laisse partir. Faux : l'appareil ne peut pas la conserver, elle ne part pas.
    private func enqueueCorrection<Value: Encodable>(_ value: Value, operation: UUID, kind: SchoolCommandKind,
                                                     observation: SchoolObservation) -> Bool {
        errorMessage = nil; confirmation = nil; correctionNotices[observation.id] = nil
        do {
            let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
            let command = PendingSchoolCommand(id: operation, scope: scope, kind: kind, resourceVersion: observation.version,
                createdAt: Date(), body: try encoder.encode(value), resourceID: observation.id, routeResourceID: lessonID)
            try correctionStore.save(command)
            corrections.append(SchoolObservationCorrection(command: command, state: .queued))
            driveCorrection(observation.id)
            return true
        } catch {
            errorMessage = SchoolObservationCorrectionText.unkept
            return false
        }
    }

    private func driveCorrection(_ observationID: UUID) {
        guard !correctionsRunning.contains(observationID) else { return }
        correctionsRunning.insert(observationID)
        let epoch = correctionEpoch
        Task { await runCorrection(observationID, epoch: epoch) }
    }

    private func runCorrection(_ observationID: UUID, epoch: UUID) async {
        defer { correctionsRunning.remove(observationID) }
        guard let index = corrections.firstIndex(where: { $0.observationID == observationID }),
              corrections[index].state == .queued else { return }
        corrections[index].state = .sending
        let command = corrections[index].command
        do {
            _ = try await authorizedLesson()
            guard epoch == correctionEpoch, !accessRevoked else { return }
            _ = try await client.send(command, validateContinuation: { [self] in
                guard epoch == correctionEpoch, !accessRevoked else { throw CancellationError() }
            })
            // Réponse de l'école reçue : la demande quitte le coffre, même si l'écran a été fermé entre-temps.
            try? correctionStore.remove(command)
            guard epoch == correctionEpoch else { return }
            corrections.removeAll { $0.id == command.id }
            confirmation = command.kind == .removeObservation ? "Observation retirée." : "Observation enregistrée."
            await reloadAfterCorrections()
        } catch {
            guard epoch == correctionEpoch, !accessRevoked else { return }
            settleFailedCorrection(command, error)
        }
    }

    private func settleFailedCorrection(_ command: PendingSchoolCommand, _ error: any Error) {
        if isRevoked(error) { fail(error); return }
        if let refusal = error as? SchoolObservationFailure, refusal.permitsFreshCorrection {
            // Refus motivé : la demande s'arrête, la ligne dit pourquoi et l'observation se relit sans effacer les autres demandes.
            try? correctionStore.remove(command)
            corrections.removeAll { $0.id == command.id }
            if let observationID = command.resourceID {
                correctionNotices[observationID] = refusal.errorDescription ?? SchoolObservationFailure.unavailable.localizedDescription
            }
            Task { await reloadAfterCorrections() }
            return
        }
        // Panne ou réponse perdue : peut-être enregistrée. Elle reste conservée, à reprendre ou à abandonner par la personne.
        guard let index = corrections.firstIndex(where: { $0.id == command.id }) else { return }
        corrections[index].state = .uncertain((error as? LocalizedError)?.errorDescription
            ?? SchoolObservationFailure.unavailable.localizedDescription)
    }

    /// Une seule relecture quand plus aucune demande ne part : elle ne remplace pas la projection des autres.
    private func reloadAfterCorrections() async {
        guard !corrections.contains(where: { $0.state == .queued || $0.state == .sending }) else { return }
        await load()
    }

    /// Même demande, même opération : l'école ne l'enregistre pas deux fois.
    func retryCorrection(_ observationID: UUID) {
        guard let index = corrections.firstIndex(where: { $0.observationID == observationID }),
              case .uncertain = corrections[index].state, canCorrect else { return }
        corrections[index].state = .queued
        driveCorrection(observationID)
    }

    /// Abandonne la demande à reprendre ; l'école l'a peut-être reçue, la leçon se relit pour le montrer.
    func abandonCorrection(_ observationID: UUID) async {
        guard let current = self.correction(for: observationID), case .uncertain = current.state else { return }
        try? correctionStore.remove(current.command)
        corrections.removeAll { $0.id == current.id }
        await reloadAfterCorrections()
    }

    /// Demandes laissées par une session précédente : à reprendre ou à abandonner par la personne, jamais renvoyées d'elles-mêmes.
    private func restoreCorrections() {
        guard !didRestoreCorrections else { return }
        didRestoreCorrections = true
        guard let commands = try? correctionStore.commands(scope: scope, lessonID: lessonID) else { return }
        for command in commands where command.hasValidTarget && command.resourceID != nil && !corrections.contains(where: { $0.id == command.id }) {
            corrections.append(SchoolObservationCorrection(command: command, state: .uncertain(SchoolObservationCorrectionText.restored)))
        }
    }
    func verifyPending() async {
        guard canRetry, let command = rereadPending() else { return }
        let request = generation; isBusy = true; isFirstSend = false; errorMessage = nil
        do {
            try await client.verifyScope(scope)
            guard valid(request) else { return }
            _ = try await client.receipt(for: command)
            // Une preuve vérifiée reste acquittable même si l’écran a été fermé entre-temps.
            try outbox.remove(command)
            guard valid(request) else { return }
            pending = nil; isBusy = false
            confirmation = command.observationUndoOperationID != nil ? "Observation retirée." : "L’école confirme l’enregistrement de la demande."
            await load()
        } catch SchoolObservationFailure.notFound {
            // L’école répond sans ambiguïté qu’elle n’a pas ce reçu : ce n’est pas un retrait de droits.
            guard valid(request) else { return }
            var observationExists = false
            if command.observationUndoOperationID != nil {
                // Annulation en attente : la création peut exister sans son retrait. Elle seule décide.
                do { _ = try await client.receipt(for: command.withoutObservationUndo); observationExists = true }
                catch SchoolObservationFailure.notFound { }
                catch { guard valid(request) else { return }; isBusy = false; fail(error); return }
                guard valid(request) else { return }
            }
            isBusy = false
            if observationExists {
                errorMessage = "L’école a enregistré l’observation, pas encore son retrait. Renvoie la demande pour le terminer."
            } else {
                absentPendingID = command.id
            }
        } catch { guard valid(request) else { return }; isBusy = false; fail(error) }
    }
    /// Retire une demande que l’école ne connaît pas, puis relit la leçon : rien n’est supposé enregistré.
    func abandonPending() async {
        guard pendingAbsent, canRetry, let command = rereadPending(), command.id == absentPendingID else { return }
        do { try outbox.remove(command) }
        catch { storageAccessible = false; fail(error); return }
        pending = nil; absentPendingID = nil; errorMessage = nil; confirmation = nil
        await load()
    }
    func retryPending() async -> Bool {
        guard canRetry, let command = rereadPending() else { return false }
        return await transmit(command, fresh: false)
    }

    private func rereadPending() -> PendingSchoolCommand? {
        do {
            guard let current = try storedPending(), current.scope == scope,
                  current.kind.isObservation, current.routeResourceID == lessonID else { return nil }
            pending = current
            return current
        } catch { fail(error); return nil }
    }

    /// Demande conservée de cette leçon (ou d'une autre portée d'accès) à vérifier ou à reprendre, affichée telle
    /// quelle. Ce n'est pas la barrière des écritures : elle vient de `pending(for:refusing:)`.
    private func storedPending() throws -> PendingSchoolCommand? {
        try outbox.pendingCommands(for: scope).first {
            $0.scope != scope || $0.routeResourceID == lessonID || $0.resourceID == lessonID
        }
    }

    private func submit<Value: Encodable>(_ value: Value, operation: UUID, kind: SchoolCommandKind, resourceID: UUID?, version: Int) async -> Bool {
        guard canMutate else { return false }
        let request = generation; isBusy = true; isFirstSend = true; errorMessage = nil; confirmation = nil
        do {
            let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
            let command = PendingSchoolCommand(id: operation, scope: scope, kind: kind, resourceVersion: version,
                createdAt: Date(), body: try encoder.encode(value), resourceID: resourceID, routeResourceID: lessonID)
            do { try outbox.save(command); pending = command }
            catch {
                storageAccessible = false
                pending = try? storedPending()
                throw error
            }
            return await transmit(command, fresh: true)
        } catch { guard valid(request) else { return false }; isBusy = false; fail(error); return false }
    }
    private func transmit(_ command: PendingSchoolCommand, fresh: Bool) async -> Bool {
        guard !accessRevoked, command.scope == scope, command.routeResourceID == lessonID else { return false }
        let request = generation; isBusy = true; isFirstSend = fresh; errorMessage = nil; confirmation = nil
        var sent = false
        do {
            _ = try await authorizedLesson()
            guard valid(request) else { return false }
            try outbox.save(command) // Barrière de durabilité aussi avant chaque reprise.
            sent = true
            _ = try await client.send(command, validateContinuation: { [self] in
                guard valid(request) else { throw CancellationError() }
            })
            try outbox.remove(command)
            guard valid(request) else { return true }
            pending = nil; isBusy = false
            confirmation = command.kind == .removeObservation || command.observationUndoOperationID != nil
                ? "Observation retirée." : "Observation enregistrée."
            await load(); return true
        } catch {
            if fresh && sent, let refusal = error as? SchoolObservationFailure, refusal.permitsFreshCorrection {
                do { try outbox.remove(command) }
                catch { guard valid(request) else { return false }; isBusy = false; storageAccessible = false; fail(error); return false }
                guard valid(request) else { return false }
                pending = nil
                if refusal == .conflict || refusal == .reviewRequired { loaded = false }
            }
            guard valid(request) else { return false }
            isBusy = false; fail(error); return false
        }
    }
    private func authorizedLesson() async throws -> SchoolLesson {
        try await client.verifyScope(scope)
        let value = try await client.agenda.lesson(schoolID: scope.schoolID, id: lessonID)
        guard value.schoolId == scope.schoolID, value.id == lessonID,
              value.instructorMembershipId == scope.membershipID else { throw SchoolObservationFailure.forbidden }
        return value
    }
    private func valid(_ request: UUID) -> Bool { request == generation && !accessRevoked }
    private func isRevoked(_ error: any Error) -> Bool {
        if SchoolTrainingAccess.isRevoked(error) || error as? SchoolAPIError == .identityNotLinked { return true }
        if let error = error as? SchoolObservationFailure { return error == .unauthorized || error == .forbidden }
        if let error = error as? SchoolAgendaFailure {
            switch error { case .authentication, .forbidden: return true; default: return false }
        }
        return false
    }
    private func fail(_ error: any Error) {
        if isRevoked(error) { invalidate() }
        errorMessage = (error as? LocalizedError)?.errorDescription ?? SchoolObservationFailure.unavailable.localizedDescription
    }
}
