import Foundation

struct SchoolCommercialTerms: SchoolCatalogRecord {
    let id: UUID, schoolId: UUID
    let version: Int
    let label: String, termsText: String, validFrom: String
    let validUntil: String?
    let approved: Bool
}
struct SchoolServiceProduct: SchoolCatalogRecord {
    let id: UUID, schoolId: UUID
    let version: Int
    let productKey: String, label: String, type: String
    let categoryCode: String?, durationMinutes: Int?
    let siteId: UUID?
    let unitLabel: String
    let unitPriceCents: Int64
    let validFrom: String, validUntil: String?
    let termsVersionId: UUID
    let enabled: Bool
    var current: Bool? = nil
}
struct SchoolPlanningDefaults: SchoolCatalogRecord {
    let id: UUID, schoolId: UUID
    let version: Int
    let trainingCategoryCode: String?, serviceProductKey: String?

    /// Une préférence choisit seulement une formation existante, sans arbitrer une ambiguïté.
    func trainingID(in trainings: [SchoolTraining]) -> UUID? {
        let active = trainings.filter { $0.status == "ACTIVE" }
        if active.count == 1 { return active.first?.id }
        let matching = active.filter { $0.categoryCode == trainingCategoryCode }
        return matching.count == 1 ? matching.first?.id : nil
    }
}
struct SchoolAvailabilityRule: SchoolCatalogRecord {
    let id: UUID, schoolId: UUID
    let version: Int
    let instructorMembershipId: UUID
    let weekdays: [Int]
    let localStart: String, localEnd: String, validFrom: String
    let validUntil: String?
}
struct SchoolClosure: SchoolCatalogRecord {
    let id: UUID, schoolId: UUID
    let version: Int
    let instructorMembershipId: UUID
    let startsAt: String, endsAt: String
    let reason: String?
}

/// The learner participates in local response identity; the server resolves it from the training.
struct SchoolPlanningSlotRequest: Equatable {
    let learnerID: UUID, trainingID: UUID, instructorID: UUID
    let startsAt: Date, endsAt: Date
    let timeZone: String
    let bufferMinutes: Int
    let excludedLessonID: UUID?
}

struct SchoolPlanningSlotAvailability: Decodable, Equatable {
    let available: Bool
    let reasonCode: String?

    private enum CodingKeys: String, CodingKey { case available, reasonCode }
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        available = try values.decode(Bool.self, forKey: .available)
        guard values.contains(.reasonCode) else { throw SchoolPlanningFailure.invalidResponse }
        reasonCode = try values.decodeIfPresent(String.self, forKey: .reasonCode)
        guard available ? reasonCode == nil : ["SLOT_UNAVAILABLE", "SLOT_CONFLICT"].contains(reasonCode ?? "") else {
            throw SchoolPlanningFailure.invalidResponse
        }
    }
    var refusalMessage: String? {
        switch reasonCode {
        case "SLOT_UNAVAILABLE": "Le moniteur n’est pas disponible à cet horaire."
        case "SLOT_CONFLICT": "Le moniteur ou l’élève a déjà un rendez-vous sur ce créneau."
        default: nil
        }
    }
}

/// Recherche du prochain créneau libre (extension `GET …/lessons/next-slot`). Le serveur seul voit les occupations
/// privées de l’élève et du moniteur ; il ne renvoie qu’un début et une fin, ou l’absence de créneau.
struct SchoolPlanningNextSlotRequest: Equatable {
    let learnerID: UUID, trainingID: UUID, instructorID: UUID
    let durationMinutes: Int, bufferMinutes: Int
    let timeZone: String
    /// Début de la recherche ; le serveur ne propose jamais moins de cinq minutes après maintenant.
    let from: Date
}

struct SchoolPlanningNextSlot: Decodable, Equatable {
    let startsAt: Date?, endsAt: Date?
    /// Dernier jour civil examiné (« AAAA-MM-JJ », fuseau de l’école).
    let searchedThrough: String
    let timeZone: String

    private struct Slot: Decodable { let plannedStart: String; let plannedEnd: String }
    private enum CodingKeys: String, CodingKey { case slot, searchedThrough, timeZone }
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        guard values.contains(.slot) else { throw SchoolPlanningFailure.invalidResponse }
        searchedThrough = try values.decode(String.self, forKey: .searchedThrough)
        timeZone = try values.decode(String.self, forKey: .timeZone)
        guard Self.startOfCivilDay(searchedThrough, zone: timeZone) != nil else { throw SchoolPlanningFailure.invalidResponse }
        if let slot = try values.decodeIfPresent(Slot.self, forKey: .slot) {
            guard let start = SchoolLesson.date(slot.plannedStart), let end = SchoolLesson.date(slot.plannedEnd),
                  end > start, end.timeIntervalSince(start) <= 480 * 60 else { throw SchoolPlanningFailure.invalidResponse }
            startsAt = start; endsAt = end
        } else {
            startsAt = nil; endsAt = nil
        }
    }

    /// Minuit d’un jour civil « AAAA-MM-JJ » dans le fuseau donné ; nil si la valeur n’est pas un jour réel.
    static func startOfCivilDay(_ value: String, zone: String) -> Date? {
        let parts = value.split(separator: "-", omittingEmptySubsequences: false)
        guard value.count == 10, parts.count == 3, let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2]),
              let timeZone = TimeZone(identifier: zone) else { return nil }
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = timeZone
        guard let date = calendar.date(from: DateComponents(year: year, month: month, day: day)) else { return nil }
        let read = calendar.dateComponents([.year, .month, .day], from: date)
        guard read.year == year, read.month == month, read.day == day else { return nil }
        return calendar.startOfDay(for: date)
    }
    /// Minuit du jour civil suivant, pour reprendre une recherche restée sans créneau.
    static func startOfNextCivilDay(after value: String, zone: String) -> Date? {
        guard let start = startOfCivilDay(value, zone: zone), let timeZone = TimeZone(identifier: zone) else { return nil }
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = timeZone
        return calendar.date(byAdding: .day, value: 1, to: start).map { calendar.startOfDay(for: $0) }
    }
}

enum SchoolPlanningFailure: Error, LocalizedError, Equatable {
    case unauthorized, forbidden, unavailable, invalidResponse, notFound, conflict, rejected(String)
    /// Refus commercial (`403 MODULE_NOT_ENTITLED`, #455) : un usage nouveau hors des droits de l’école. Ce n’est pas un accès
    /// perdu : rien n’est retiré de l’écran, la demande s’arrête et les droits de l’école sont relus.
    case notEntitled(String)
    var errorDescription: String? {
        switch self {
        case .unauthorized: "Reconnecte-toi pour retrouver ton planning."
        case .forbidden: "Tes accès ont changé. Actualise ton école avant de continuer."
        case .unavailable: "L’école est momentanément inaccessible. Toute demande en attente reste conservée."
        case .invalidResponse: "La réponse de l’école n’a pas pu être vérifiée."
        case .notFound: "Cette information n’est pas disponible avec tes accès actuels."
        case .conflict: "Ces informations ont changé. Recharge-les avant de confirmer."
        case .rejected(let message), .notEntitled(let message): message
        }
    }
    var definitiveRejection: Bool {
        switch self { case .conflict, .rejected, .notEntitled: true; default: false }
    }
    /// Annonce un refus commercial avant de le lever, pour que les droits de l’école soient relus aussitôt (#455).
    @MainActor func announced() -> SchoolPlanningFailure {
        if case .notEntitled = self { SchoolEntitlementsSignal.moduleRefused() }
        return self
    }
}

@MainActor final class SchoolPlanningClient {
    let baseURL: URL
    private let tokenSource: any AccessTokenSource
    private let transport: any SchoolHTTPTransport
    /// Horloge de la barrière de créneau, injectable pour que les tests ne dépendent pas du jour réel.
    private let now: @Sendable () -> Date
    let catalog: SchoolCatalogClient
    let reader: DrivyAPIClient
    init(baseURL: URL, tokenSource: any AccessTokenSource, transport: any SchoolHTTPTransport = SchoolURLSessionTransport(),
         now: @escaping @Sendable () -> Date = { Date() }) {
        self.baseURL = baseURL; self.tokenSource = tokenSource; self.transport = transport; self.now = now
        catalog = SchoolCatalogClient(baseURL: baseURL, tokenSource: tokenSource, transport: transport)
        reader = DrivyAPIClient(baseURL: baseURL, tokenSource: tokenSource, transport: transport)
    }

    /// Même instant que la barrière : la feuille n’offre pas un renvoi que le client refusera.
    var currentDate: Date { now() }

    func records<Value: SchoolCatalogRecord>(_ schoolID: UUID, path: [String], query: [URLQueryItem] = []) async throws -> [Value] {
        var records: [Value] = [], cursor: String?, seen = Set<String>()
        repeat {
            var parameters = query + [URLQueryItem(name: "limit", value: "100")]
            if let cursor { parameters.append(URLQueryItem(name: "cursor", value: cursor)) }
            let page: SchoolPage<Value> = try await request(schoolID, path, query: parameters)
            guard page.items.allSatisfy({ $0.schoolId == schoolID && $0.version > 0 }), records.count + page.items.count <= 10_000 else { throw SchoolPlanningFailure.invalidResponse }
            records.append(contentsOf: page.items); cursor = page.nextCursor
            if let cursor, !seen.insert(cursor).inserted { throw SchoolPlanningFailure.invalidResponse }
        } while cursor != nil
        guard Set(records.map(\.id)).count == records.count else { throw SchoolPlanningFailure.invalidResponse }
        return records
    }
    func receipt(for command: PendingSchoolCommand) async throws -> SchoolOperationReceipt {
        let result: SchoolOperationReceipt = try await request(command.scope.schoolID, ["operations", command.id.uuidString])
        guard command.matches(result) else { throw SchoolPlanningFailure.invalidResponse }
        return result
    }
    func lesson(schoolID: UUID, id: UUID) async throws -> SchoolLesson {
        let lesson: SchoolLesson = try await request(schoolID, ["lessons", id.uuidString])
        guard lesson.id == id, lesson.schoolId == schoolID, lesson.version > 0,
              lesson.startsAt != nil, lesson.endsAt != nil else { throw SchoolPlanningFailure.invalidResponse }
        return lesson
    }
    /// Leçons les plus récentes d’une formation, une seule page : de quoi reprendre le dernier lieu sans lire tout l’historique.
    func recentLessons(schoolID: UUID, trainingID: UUID, limit: Int = 20) async throws -> [SchoolLesson] {
        let page: SchoolPage<SchoolLesson> = try await request(schoolID, ["lessons"], query: [
            URLQueryItem(name: "trainingId", value: trainingID.uuidString), URLQueryItem(name: "order", value: "desc"),
            URLQueryItem(name: "limit", value: String(limit))])
        guard page.items.allSatisfy({ $0.schoolId == schoolID && $0.version > 0 }) else { throw SchoolPlanningFailure.invalidResponse }
        return page.items
    }
    func defaults(schoolID: UUID, membershipID: UUID) async throws -> SchoolPlanningDefaults {
        let result: SchoolPlanningDefaults = try await request(schoolID, ["planning-defaults"])
        guard result.schoolId == schoolID, result.id == membershipID, result.version > 0 else { throw SchoolPlanningFailure.invalidResponse }
        return result
    }
    func availability(schoolID: UUID, slot: SchoolPlanningSlotRequest) async throws -> SchoolPlanningSlotAvailability {
        let iso = ISO8601DateFormatter()
        var query = [URLQueryItem(name: "trainingId", value: slot.trainingID.uuidString),
            URLQueryItem(name: "instructorMembershipId", value: slot.instructorID.uuidString),
            URLQueryItem(name: "plannedStart", value: iso.string(from: slot.startsAt)),
            URLQueryItem(name: "plannedEnd", value: iso.string(from: slot.endsAt)),
            URLQueryItem(name: "timeZone", value: slot.timeZone),
            URLQueryItem(name: "bufferMinutes", value: String(slot.bufferMinutes))]
        if let id = slot.excludedLessonID { query.append(URLQueryItem(name: "excludeLessonId", value: id.uuidString)) }
        return try await request(schoolID, ["lessons", "availability"], query: query)
    }
    func nextSlot(schoolID: UUID, request search: SchoolPlanningNextSlotRequest) async throws -> SchoolPlanningNextSlot {
        let query = [URLQueryItem(name: "trainingId", value: search.trainingID.uuidString),
            URLQueryItem(name: "instructorMembershipId", value: search.instructorID.uuidString),
            URLQueryItem(name: "durationMinutes", value: String(search.durationMinutes)),
            URLQueryItem(name: "bufferMinutes", value: String(search.bufferMinutes)),
            URLQueryItem(name: "timeZone", value: search.timeZone),
            URLQueryItem(name: "from", value: ISO8601DateFormatter().string(from: search.from))]
        let result: SchoolPlanningNextSlot = try await request(schoolID, ["lessons", "next-slot"], query: query)
        guard result.timeZone == search.timeZone else { throw SchoolPlanningFailure.invalidResponse }
        if let start = result.startsAt, let end = result.endsAt {
            // L’instant envoyé perd ses fractions de seconde : une seconde de tolérance, jamais un début antérieur.
            guard start > search.from.addingTimeInterval(-1),
                  Int(end.timeIntervalSince(start).rounded()) == search.durationMinutes * 60 else { throw SchoolPlanningFailure.invalidResponse }
        }
        return result
    }
    @discardableResult func send(_ command: PendingSchoolCommand, admission: SchoolCommandSendAdmission? = nil) async throws -> SchoolOperationReceipt? {
        guard command.kind.isPlanning, command.hasValidTarget, command.scope.apiBaseURL == baseURL.absoluteString,
              let object = try? JSONSerialization.jsonObject(with: command.body) as? [String: Any],
              UUID(uuidString: object["operationId"] as? String ?? "") == command.id else { throw SchoolPlanningFailure.invalidResponse }
        // L’annulation locale ne couvre que le pilote (#106 L2) : une autre famille garde son propre contrat.
        if let admission {
            guard command.kind == .createLesson || command.kind == .moveLesson else { throw SchoolPlanningFailure.invalidResponse }
            try admission.check(command)
        }
        // Déjà inadmissible : aucun jeton n’est demandé, aucun paquet ne part.
        try requireAdmissibleLessonStart(command)
        if command.kind == .startLessonNow { _ = try await startNow(command); return nil }
        var path: [String]
        switch command.kind {
        case .savePlanningDefaults: path = ["planning-defaults"]
        case .createLesson: path = ["lessons"]
        case .moveLesson, .cancelLesson:
            guard let id = command.resourceID else { throw SchoolPlanningFailure.invalidResponse }
            path = ["lessons", id.uuidString, command.kind == .moveLesson ? "move" : "cancel"]
        case .createCommercialTerms: path = ["commercial-terms"]
        case .createServiceProduct: path = ["service-products"]
        case .createAvailabilityRule: path = ["availability-rules"]
        case .updateAvailabilityRule:
            guard let id = command.resourceID else { throw SchoolPlanningFailure.invalidResponse }
            path = ["availability-rules", id.uuidString]
        case .createClosure: path = ["closures"]
        case .removeAvailabilityRule, .removeClosure:
            guard let id = command.resourceID else { throw SchoolPlanningFailure.invalidResponse }
            path = [command.kind == .removeClosure ? "closures" : "availability-rules", id.uuidString, "remove"]
        default: throw SchoolPlanningFailure.invalidResponse
        }
        let _: MutationAcknowledgement = try await request(command.scope.schoolID, path, command: command, admission: admission)
        // AP72 confirms both the operation and its target; a bare HTTP success is insufficient.
        // Once the write answered 200/201, a missing or unreadable proof is an uncertainty to verify,
        // never a fresh refusal: the command stays queued instead of being dropped as « rien n’a été enregistré ».
        do { return try await receipt(for: command) }
        catch is CancellationError { throw CancellationError() }
        catch let failure as SchoolPlanningFailure where failure == .unauthorized || failure == .forbidden { throw failure }
        catch { throw SchoolPlanningFailure.unavailable }
    }
    /// « Démarrer une leçon » (extension start-now) : le serveur fixe le début à maintenant, la durée, la prestation
    /// courante et le moniteur appelant, puis renvoie la leçon. La leçon renvoyée tient lieu de preuve ;
    /// une réponse perdue se vérifie ensuite par le reçu AP72.
    func startNow(_ command: PendingSchoolCommand) async throws -> SchoolLesson {
        guard command.kind == .startLessonNow, command.hasValidTarget, command.scope.apiBaseURL == baseURL.absoluteString,
              let trainingID = command.routeResourceID,
              let object = try? JSONSerialization.jsonObject(with: command.body) as? [String: Any],
              UUID(uuidString: object["operationId"] as? String ?? "") == command.id else { throw SchoolPlanningFailure.invalidResponse }
        let lesson: SchoolLesson
        do { lesson = try await request(command.scope.schoolID, ["lessons", "start-now"], command: command, statuses: [200, 201]) }
        catch SchoolPlanningFailure.rejected(let text) where text == Self.slotConflictMessage {
            // Le serveur reste anonyme sur le rendez-vous en cause ; pour une leçon immédiate, on dit quoi faire.
            throw SchoolPlanningFailure.rejected(Self.startNowConflictMessage)
        }
        guard lesson.schoolId == command.scope.schoolID, lesson.trainingId == trainingID, lesson.status == "PLANNED",
              lesson.instructorMembershipId == command.scope.membershipID, lesson.version > 0,
              let start = lesson.startsAt, let end = lesson.endsAt, end > start else { throw SchoolPlanningFailure.invalidResponse }
        return lesson
    }
    private struct MutationAcknowledgement: Decodable { }
    private struct Envelope<Value: Decodable>: Decodable { let data: Value; let requestId: String; let serverTime: String }
    private struct Problem: Decodable { let code: String; let title: String? }
    @MainActor private final class PinnedToken: AccessTokenSource {
        let value: String
        init(_ value: String) { self.value = value }
        func accessToken() async throws -> String { value }
    }
    private func request<Value: Decodable>(_ schoolID: UUID, _ path: [String], query: [URLQueryItem] = [], command: PendingSchoolCommand? = nil,
                                          admission: SchoolCommandSendAdmission? = nil, statuses: Set<Int>? = nil) async throws -> Value {
        guard DrivyAPIClient.permits(baseURL) else { throw SchoolPlanningFailure.invalidResponse }
        var url = baseURL
        for part in ["v1", "schools", schoolID.uuidString] + path { url.appendPathComponent(part) }
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { throw SchoolPlanningFailure.invalidResponse }
        if !query.isEmpty { components.queryItems = query }
        guard let target = components.url else { throw SchoolPlanningFailure.invalidResponse }
        let token = try await accessToken()
        // L’annulation décidée pendant l’attente du jeton ferme l’émission avant même la lecture d’identité.
        if let admission, let command { try admission.check(command) }
        do { return try await perform(target, command: command, admission: admission, statuses: statuses, token: token) }
        catch SchoolPlanningFailure.unauthorized {
            // Un premier 401 peut viser un jeton que l’appareil croit encore valable : un seul renouvellement forcé
            // et un seul nouvel essai, même opération et même clé d’idempotence (le 401 précède tout traitement).
            guard await tokenSource.invalidateAccessToken(token) else { throw SchoolPlanningFailure.unauthorized }
            let renewed = try await accessToken()
            guard renewed != token else { throw SchoolPlanningFailure.unauthorized }
            // Une mutation déjà remise reste remise : la vérification laisse passer cette répétition (handOff idempotent).
            if let admission, let command { try admission.check(command) }
            return try await perform(target, command: command, admission: admission, statuses: statuses, token: renewed)
        }
    }
    private func accessToken() async throws -> String {
        let token: String
        do { token = try await tokenSource.accessToken() }
        catch IdentityFailure.reauthentication { throw SchoolPlanningFailure.unauthorized }
        catch { throw error.unlessCancelled(SchoolPlanningFailure.unavailable) }
        guard !token.isEmpty, token.utf8.allSatisfy({ $0 > 32 && $0 < 127 }) else { throw SchoolPlanningFailure.unauthorized }
        return token
    }
    /// Le créneau est relu à l’instant exact de l’écriture, après le jeton, `/me` et un éventuel renouvellement 401.
    private func requireAdmissibleLessonStart(_ command: PendingSchoolCommand) throws {
        guard SchoolPlanningRecoveryPolicy.permitsWrite(command, at: now()) else {
            throw SchoolPlanningWriteRefusal.lessonStartNotAdmissible
        }
    }
    private func perform<Value: Decodable>(_ target: URL, command: PendingSchoolCommand?, admission: SchoolCommandSendAdmission? = nil,
                                           statuses: Set<Int>?, token: String) async throws -> Value {
        if let command {
            let person = try await DrivyAPIClient(baseURL: baseURL, tokenSource: PinnedToken(token), transport: transport).me()
            guard person.personId == command.scope.personID, person.memberships.contains(where: {
                $0.membershipId == command.scope.membershipID && $0.schoolId == command.scope.schoolID
                    && $0.accessEpoch == command.scope.accessEpoch
            }) else { throw SchoolPlanningFailure.forbidden }
        }
        try Task.checkCancellation()
        // Annulation et créneau sont relus à l’instant exact de l’écriture, après le jeton et `/me`.
        if let admission, let command { try admission.check(command) }
        if let command { try requireAdmissibleLessonStart(command) }
        var request = URLRequest(url: target)
        if let command { request.httpMethod = [.updateAvailabilityRule, .savePlanningDefaults].contains(command.kind) ? "PUT" : "POST" }
        else { request.httpMethod = "GET" }
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json, application/problem+json", forHTTPHeaderField: "Accept")
        request.setValue("no-store", forHTTPHeaderField: "Cache-Control")
        if let command {
            request.httpBody = command.body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue(command.id.uuidString, forHTTPHeaderField: "Idempotency-Key")
            if command.resourceVersion > 0 { request.setValue("\"\(command.ifMatchVersion)\"", forHTTPHeaderField: "If-Match") }
        }
        let response: SchoolHTTPResponse
        // Dernière transition synchrone, immédiatement avant la remise au transport : aucune suspension entre
        // le verdict de l’admission et l’émission de la mutation.
        if let admission, let command { try admission.handOff(command) }
        // Une requête interrompue reste une interruption : elle n’est ni un refus ni une panne de l’école.
        do { response = try await transport.send(request) } catch { throw error.unlessCancelled(SchoolPlanningFailure.unavailable) }
        try Task.checkCancellation()
        guard response.url == target, response.data.count <= SchoolURLSessionTransport.maximumResponseBytes else { throw SchoolPlanningFailure.invalidResponse }
        let contentType = response.contentType?.split(separator: ";").first?.trimmingCharacters(in: .whitespaces).lowercased()
        let expectedStatus = command.map { $0.resourceVersion == 0 ? 201 : 200 } ?? 200
        guard (statuses ?? [expectedStatus]).contains(response.status) else {
            let problem = contentType == "application/problem+json" ? (try? JSONDecoder().decode(Problem.self, from: response.data)) : nil
            throw Self.failure(response.status, problem?.code, title: problem?.title).announced()
        }
        guard contentType == "application/json" else { throw SchoolPlanningFailure.invalidResponse }
        do {
            let result = try JSONDecoder().decode(Envelope<Value>.self, from: response.data)
            guard !result.requestId.isEmpty, SchoolLesson.date(result.serverTime) != nil else { throw SchoolPlanningFailure.invalidResponse }
            return result.data
        } catch { throw SchoolPlanningFailure.invalidResponse }
    }
    static let slotConflictMessage = "Le moniteur ou l’élève a déjà un rendez-vous sur ce créneau."
    static let startNowConflictMessage = "Toi ou l’élève avez un rendez-vous pendant la durée de cette leçon. Planifie-la à un autre moment."
    static let commercialClosureMessage = "L’abonnement de ton école ne permet pas cette action. L’historique reste consultable."
    static func failure(_ status: Int, _ code: String?, title: String? = nil) -> SchoolPlanningFailure {
        if status == 401 { return .unauthorized }
        // Fermeture commerciale (essai terminé, contrat résilié, école suspendue) : ce n’est pas un accès perdu. Le titre de l’école
        // dit la marche à suivre ; le refus est définitif, la demande n’est pas renvoyée.
        if status == 403 && code == "MODULE_NOT_ENTITLED" {
            let text = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return .notEntitled(text.isEmpty || text.count > 300 ? commercialClosureMessage : text)
        }
        if status == 403 { return .forbidden }
        if status == 404 { return .notFound }; if status == 412 && code == "VERSION_CONFLICT" { return .conflict }
        let messages = [
            "SLOT_UNAVAILABLE": "Ce créneau n’est pas disponible pour ce moniteur.",
            "RESERVATION_CONFLICT": "Le moniteur ou l’élève a déjà un rendez-vous sur ce créneau.",
            "SLOT_CONFLICT": slotConflictMessage,
            "EXISTING_BOOKINGS": "Des leçons sont déjà planifiées sur cette période. Déplace-les avant de fermer ce créneau.",
            "PROFILE_POLICY_NOT_READY": "L’administration doit publier les champs du profil avant de planifier.",
            "PROFILE_INCOMPLETE": "Le profil de l’élève doit être complété avant de planifier.",
            "PROFILE_ACTION_REQUIRED": "Le profil de l’élève doit être complété avant de planifier.",
            "INSTRUCTOR_NOT_ASSIGNED": "Le moniteur doit être affecté à cette formation, avec des dates couvrant le rendez-vous.",
            "LEARNER_NOT_ACTIVE": "Le compte de cet élève n’est plus actif dans cette école.",
            "TRAINING_NOT_ACTIVE": "La formation doit être active dans un dossier non archivé.",
            "COMMERCIAL_SELECTION_INVALID": "La prestation et ses conditions doivent être valides à la date choisie.",
            "COMMERCIAL_QUANTITY_MISMATCH": "La durée doit correspondre à la quantité de la prestation choisie.",
            "PRICE_OVERRIDE_REQUIRED": "Le prix doit correspondre à la prestation choisie.",
            "LESSON_COMMERCIAL_CHANGE_REQUIRED": "Un changement de durée exige un nouvel accord commercial.",
            "INVALID_TIME_ZONE": "Utilise le fuseau horaire de l’école affiché.",
            "INVALID_SERVICE_PRODUCT": "Précise la catégorie et la durée de cette prestation.",
            "SCHOOL_NOT_ACTIVE": "L’école doit être active pour planifier une leçon.",
            "OFFERING_NOT_READY": "La formation nécessite une offre active et une procédure approuvée.",
            "SCHOOL_POLICY_CHANGED": "La procédure de la formation a changé. Recharge-la avant de confirmer.",
            "COMMERCIAL_TERMS_NOT_APPROVED": "Choisis des conditions commerciales approuvées.",
            "LESSON_CLOSED": "Cette leçon est déjà terminée ou annulée.",
            "LESSON_STARTED": "Cette leçon a déjà commencé : elle ne peut plus être déplacée ni annulée.",
            "INVALID_INTERVAL": "Vérifie les dates, les horaires et la durée de cette réservation.",
            "INVALID_REQUEST": "Vérifie les informations saisies avant de confirmer."
        ]
        if (400...499).contains(status), let code, let message = messages[code] { return .rejected(message) }
        // Tout autre refus 4xx motivé par l’école est définitif : son explication (en français) est affichée.
        // Un identifiant d’opération déjà utilisé reste à vérifier ; un délai dépassé (408) ne dit rien du résultat.
        if (400...499).contains(status), status != 408, status != 429, let code, code != "IDEMPOTENCY_MISMATCH" {
            let text = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return .rejected(text.isEmpty || text.count > 300 ? "L’école a refusé cette demande. Vérifie les informations puis réessaie." : text)
        }
        return status >= 500 || status == 429 || status == 408 ? .unavailable : .invalidResponse
    }
}
