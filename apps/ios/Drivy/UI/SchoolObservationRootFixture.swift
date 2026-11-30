#if DEBUG && targetEnvironment(simulator)
import Foundation
import UIKit
@preconcurrency import AppAuth

/// Serveur et fournisseur d'identité synthétiques de #469. Les vues, clients, caches et cycle de vie restent ceux de Drivy.
@MainActor final class SchoolObservationRootFixture: NSObject, SchoolHTTPTransport, IdentityAuthorizing, PasswordAuthorizing, IdentityVault {
    private enum Scenario: String { case schools, handoff, transition, offline, lesson, lessonOffline, adoption, learner, accessibility }
    private enum Account: String, Codable {
        case first, second, learner

        var id: UUID {
            switch self {
            case .first: SchoolVisualData.personID
            case .second: SchoolVisualData.identifier(601)
            case .learner: SchoolVisualData.identifier(11)
            }
        }
        var authorization: String { "Bearer r08-fixture-\(rawValue)" }
    }
    private struct Settings: Codable {
        var version = 1
        var mode = SchoolObservationRankingMode.manual
        var order: [String]?
        var visibility: [String]?
        var generation = 0
    }

    static let current: SchoolObservationRootFixture? = {
        let environment = ProcessInfo.processInfo.environment
        guard let name = environment["DRIVY_OBSERVATION_ROOT_SCENARIO"] else { return nil }
        guard let scenario = Scenario(rawValue: name), let run = environment["DRIVY_OBSERVATION_ROOT_RUN"].flatMap(UUID.init(uuidString:)),
              environment["DRIVY_VISUAL_SCREEN"] == nil, environment["DRIVY_ROOT_ENTRY_SCENARIO"] == nil else {
            preconditionFailure("Invalid observation preferences fixture configuration.")
        }
        return SchoolObservationRootFixture(scenario: scenario, run: run)
    }()

    let configuration: AppConfiguration
    private let scenario: Scenario
    private let storage: UserDefaults
    private let lessonInstant: Date
    private lazy var visual = try! SchoolVisualData.responses(learnerRole: scenario == .learner)
    private var archivedIdentity: Data?
    private var failedOperation: SchoolObservationPreferencesBody?
    private var imposed = false
    private var expectsReturnToFree = false
    private var openedLessonObservations = false
    private let otherSchool = SchoolVisualData.identifier(602)
    private let school = SchoolVisualData.schoolID
    private let catalog = SchoolObservationThemeCatalog.embedded
    private var hasTwoSchools: Bool { scenario == .schools || scenario == .handoff }
    private var schoolRoot: String { "/v1/schools/\(school.uuidString)" }
    private var lessonPath: String { schoolRoot + "/lessons/\(SchoolVisualData.plannedLessonID.uuidString)" }
    /// Le runner transmet uniquement cette projection serveur synthétique au second simulateur.
    private var handoffFile: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("r08-server-preferences.json")
    }

    private init(scenario: Scenario, run: UUID) {
        self.scenario = scenario
        let key = run.uuidString.lowercased()
        let storage = UserDefaults(suiteName: "drivy.observation-root.\(key)")!
        self.storage = storage
        lessonInstant = storage.object(forKey: "lesson-instant") as? Date ?? Date()
        configuration = AppConfiguration(apiBaseURL: URL(string: "https://r08-\(key).example.invalid")!,
            issuer: URL(string: "https://identity.example.invalid/realms/fixture")!,
            clientID: "observation-root-fixture", redirectURL: AppConfiguration.callback)
        super.init()
        storage.set(lessonInstant, forKey: "lesson-instant")
        NotificationCenter.default.addObserver(self, selector: #selector(enteredBackground),
            name: UIApplication.didEnterBackgroundNotification, object: nil)
    }

    func makeAppLock() -> AppLock {
        let lock = AppLock(store: storage)
        lock.answerOffer(enable: false)
        return lock
    }

    func makeIdentity() -> IdentitySession {
        let state = identity(scenario == .learner ? .learner : .first)
        archivedIdentity = try! StoredIdentity.encode(state, configuration: configuration)
        return IdentitySession(configuration: configuration, vault: self, authorizer: self, passwordAuthorizer: self)
    }

    func read() throws -> Data? { archivedIdentity }
    func write(_ data: Data) throws { archivedIdentity = data }
    func clear() throws { archivedIdentity = nil }

    func signIn(email: String, password: String, configuration: AppConfiguration) async throws -> OIDAuthState {
        guard email == "moniteur-b@example.invalid", !password.isEmpty, configuration == self.configuration else {
            throw IdentityFailure.invalidCredentials
        }
        return identity(.second)
    }
    func authorize(configuration: AppConfiguration, presenting: UIViewController) async throws -> OIDAuthState {
        throw IdentityFailure.invalidProvider
    }
    func freshToken(for state: OIDAuthState) async throws -> String {
        guard let token = state.lastTokenResponse?.accessToken else { throw IdentityFailure.invalidProvider }
        return token
    }
    func cancel() {}
    func handleRedirect(_ url: URL) -> Bool { false }

    private func identity(_ account: Account) -> OIDAuthState {
        let service = OIDServiceConfiguration(authorizationEndpoint: URL(string: "https://identity.example.invalid/authorize")!,
            tokenEndpoint: URL(string: "https://identity.example.invalid/token")!, issuer: configuration.issuer)
        let request = OIDCPolicy.request(service: service, configuration: configuration)
        let response = OIDAuthorizationResponse(request: request,
            parameters: ["code": "fixture-code" as NSString, "state": (request.state ?? "") as NSString])
        let token = OIDTokenResponse(request: response.tokenExchangeRequest()!, parameters: [
            "access_token": String(account.authorization.dropFirst("Bearer ".count)) as NSString,
            "refresh_token": "fixture-refresh" as NSString,
            "token_type": "Bearer" as NSString, "expires_in": NSNumber(value: 3600)
        ])
        return OIDAuthState(authorizationResponse: response, tokenResponse: token)
    }

    @objc private func enteredBackground() {
        if scenario == .transition, expectsReturnToFree {
            imposed = false
            expectsReturnToFree = false
        }
    }

    func send(_ request: URLRequest) async throws -> SchoolHTTPResponse {
        guard let url = request.url, url.scheme == "https", url.host == configuration.apiBaseURL.host,
              let account = [Account.first, .second, .learner].first(where: {
                  $0.authorization == request.value(forHTTPHeaderField: "Authorization")
              }) else { throw SchoolAPIError.invalidResponse }
        let method = request.httpMethod ?? "GET"
        let components = url.pathComponents
        if url.path == "/v1/me", method == "GET" {
            let schools = hasTwoSchools && account == .first ? [school, otherSchool] : [school]
            let person = SchoolPerson(personId: account.id, version: 1, displayName: account == .second ? "Moniteur B" : "Compte A",
                locale: "fr", memberships: schools.map { membership($0, account: account) })
            return try json(person, at: url)
        }
        guard components.count >= 4, let schoolID = UUID(uuidString: components[3]),
              schoolID == school || (schoolID == otherSchool && hasTwoSchools && account == .first)
        else { return problem("NOT_FOUND", status: 404, at: url) }
        if components.count >= 5, components[4] == "observation-preferences" {
            guard account != .learner else { return problem("FORBIDDEN", status: 403, at: url) }
            return try preferences(request, at: url, method: method, schoolID: schoolID, account: account)
        }
        // Le reste du transport est en lecture seule : pas de réseau, ni écriture scolaire depuis le profil.
        guard method == "GET" else {
            preconditionFailure("Unexpected mutation outside the synthetic preference endpoints.")
        }
        if components.count == 4 {
            let data = SchoolDetails(id: schoolID, schoolId: schoolID, version: 1, name: schoolName(schoolID),
                timeZone: "Europe/Zurich", status: "ACTIVE", contactEmail: "contact@example.invalid",
                contactPhone: nil, logoAssetId: nil, modules: .init(gpsEnabled: false, packsEnabled: false,
                    collectiveCoursesEnabled: false, courseOffersVisibleByDefault: false), configurationVersion: 1)
            return try json(data, at: url, requiredNulls: ["contactPhone", "logoAssetId"])
        }
        if url.lastPathComponent == "observation-themes" {
            let visible = reference(for: schoolID)
            let settings = SchoolObservationThemeSettings(id: schoolID, schoolId: schoolID, version: 1, canManage: false,
                themes: catalog.map { theme in
                    var theme = theme
                    theme.visible = visible.contains(theme.key)
                    return theme
                })
            return try json(settings, at: url)
        }
        if schoolID == otherSchool { return try json(EmptyPage(), at: url, requiredNulls: ["nextCursor"]) }
        if scenario == .lesson || scenario == .lessonOffline || scenario == .adoption,
           url.path == schoolRoot + "/lessons" || url.path == lessonPath {
            let lesson = try activeLesson()
            if url.path == lessonPath { return try json(lesson, at: url) }
            return try json(SchoolPage(items: [lesson], nextCursor: nil), at: url, requiredNulls: ["nextCursor"])
        }
        // Réutilise les lectures synthétiques des dossiers et formations, avec la même URL du point de vue des clients.
        var visualRequest = request
        var visualURL = URLComponents(url: url, resolvingAgainstBaseURL: false)!
        visualURL.host = "visual.drivy.invalid"
        visualRequest.url = visualURL.url
        do {
            let response = try await SchoolVisualTransport(responses: visual).send(visualRequest)
            if url.path == lessonPath + "/geo-observations", response.status == 200 {
                openedLessonObservations = true
            }
            return .init(data: response.data, status: response.status, url: url, contentType: response.contentType)
        } catch { return problem("NOT_FOUND", status: 404, at: url) }
    }

    private func settings(for account: Account) -> Settings {
        if scenario == .handoff, account == .first, let data = try? Data(contentsOf: handoffFile) {
            return try! JSONDecoder().decode(Settings.self, from: data)
        }
        guard let stored = storage.data(forKey: account.rawValue) else {
            return account == .second ? Settings(mode: .smart) : Settings()
        }
        return try! JSONDecoder().decode(Settings.self, from: stored)
    }
    private func save(_ settings: Settings, for account: Account) {
        let bytes = try! JSONEncoder().encode(settings)
        if scenario == .handoff, account == .first {
            try! FileManager.default.createDirectory(at: handoffFile.deletingLastPathComponent(), withIntermediateDirectories: true)
            try! bytes.write(to: handoffFile, options: .atomic)
        } else {
            storage.set(bytes, forKey: account.rawValue)
        }
    }

    private func preferences(_ request: URLRequest, at url: URL, method: String, schoolID: UUID, account: Account) throws -> SchoolHTTPResponse {
        if scenario == .offline || scenario == .lessonOffline { throw URLError(.notConnectedToInternet) }
        var settings = settings(for: account)
        let allowVisibility = schoolID == school && !imposed
        let reference = reference(for: schoolID)
        let body = request.httpBody ?? Data()
        switch (method, url.lastPathComponent) {
        case ("GET", "observation-preferences"):
            // La relecture déclenchée par l’ouverture de Signaler est la première à recevoir la modification distante.
            if scenario == .lesson, openedLessonObservations, settings.version == 1 {
                settings.version += 1
                settings.order = Array(catalog.map(\.key).reversed())
                settings.visibility = ["vehicle", "observation", "right-priority", "signage", "give-way"]
                save(settings, for: account)
            }
        case ("PUT", "observation-preferences"):
            let command = try JSONDecoder().decode(SchoolObservationPreferencesBody.self, from: body)
            try verify(command.operationId, version: settings.version, request: request)
            if let order = command.order {
                precondition(Set(order) == Set(catalog.map(\.key)), "The UI did not send the full order.")
            }
            if let visibility = command.visibility {
                precondition(Set(visibility.map(\.key)) == Set(catalog.map(\.key)), "The UI did not send the full visibility.")
                if scenario == .transition, settings.visibility != nil, !imposed, !expectsReturnToFree {
                    if let failedOperation {
                        precondition(command == failedOperation, "A retry must use the same operation and body.")
                        imposed = true
                        expectsReturnToFree = true
                        return problem("OBSERVATION_PERSONALIZATION_DISABLED", status: 403, at: url)
                    }
                    failedOperation = command
                    throw URLError(.notConnectedToInternet)
                }
                guard allowVisibility else { return problem("OBSERVATION_PERSONALIZATION_DISABLED", status: 403, at: url) }
                settings.visibility = visibility.filter(\.visible).map(\.key)
            }
            if let order = command.order { settings.order = order }
            if let mode = command.mode { settings.mode = mode }
        case ("POST", "presentation-reset"):
            try verify(JSONDecoder().decode(SchoolObservationResetBody.self, from: body).operationId,
                version: settings.version, request: request)
            guard allowVisibility else { return problem("OBSERVATION_PERSONALIZATION_DISABLED", status: 403, at: url) }
            settings.order = catalog.map(\.key)
            settings.visibility = reference
        case ("POST", "learning-reset"):
            try verify(JSONDecoder().decode(SchoolObservationResetBody.self, from: body).operationId,
                version: settings.version, request: request)
            settings.generation += 1
        default:
            return problem("NOT_FOUND", status: 404, at: url)
        }
        if method != "GET" {
            settings.version += 1
            save(settings, for: account)
        }

        let visible = Set(allowVisibility ? settings.visibility ?? reference : reference)
        let order = settings.order ?? catalog.map(\.key)
        let learned = settings.mode == .smart && settings.generation == 0
        let ranking = learned ? Array(catalog.map(\.key).reversed()) : settings.mode == .smart ? catalog.map(\.key) : order
        let themes = order.compactMap { key in
            catalog.first { $0.key == key }.map {
                SchoolObservationPreferencesTheme(key: key, title: $0.title, visible: visible.contains(key),
                    defaultVisible: $0.defaultVisible, defaultPosition: $0.defaultPosition,
                    schoolVisible: reference.contains(key), visibilityEditable: allowVisibility)
            }
        }
        let value = SchoolObservationPreferences(id: account.id, schoolId: schoolID, version: settings.version,
            personalizationAllowed: allowVisibility, orderCustomized: settings.order != nil,
            visibilityCustomized: allowVisibility && settings.visibility != nil, mode: settings.mode, themes: themes,
            palette: ranking.filter(visible.contains), rankedOn: settings.mode == .smart ? "2026-11-30" : nil,
            learning: .init(generation: settings.generation, since: settings.generation > 0 ? SchoolVisualData.time : nil),
            adoption: scenario == .adoption && settings.version == 1 ? legacyChoices : nil)
        return try json(value, at: url)
    }

    private var legacyChoices: SchoolObservationAdoption {
        .init(candidates: [
            .init(schoolId: school, schoolName: "Ancienne école A", mode: .manual,
                themes: catalog.map { .init(key: $0.key, visible: reference(for: school).contains($0.key)) }),
            .init(schoolId: otherSchool, schoolName: "Ancienne école B", mode: .smart,
                themes: catalog.reversed().map { .init(key: $0.key, visible: reference(for: otherSchool).contains($0.key)) })
        ])
    }

    private func verify(_ id: UUID, version: Int, request: URLRequest) throws {
        guard request.value(forHTTPHeaderField: "Idempotency-Key") == id.uuidString,
              request.value(forHTTPHeaderField: "If-Match") == "\"\(version)\"" else {
            throw SchoolAPIError.invalidResponse
        }
    }

    private func reference(for schoolID: UUID) -> [String] {
        if schoolID == otherSchool { return ["vehicle", "right-priority", "signage"] }
        return ["vehicle", "observation", "right-priority", "signage"]
    }
    private func schoolName(_ id: UUID) -> String { id == school ? "École A" : "École B" }
    private func membership(_ schoolID: UUID, account: Account) -> SchoolMembership {
        let id = schoolID == otherSchool ? SchoolVisualData.identifier(603)
            : account == .second ? SchoolVisualData.identifier(604)
            : SchoolVisualData.membershipID
        return .init(membershipId: id, schoolId: schoolID, schoolName: schoolName(schoolID),
            roles: account == .learner ? ["LEARNER"] : ["INSTRUCTOR"], grants: [], accessEpoch: 1)
    }

    private func activeLesson() throws -> SchoolLesson {
        let data = try JSONSerialization.jsonObject(with: visual[lessonPath]!) as! [String: Any]
        var lesson = data["data"] as! [String: Any]
        let date = ISO8601DateFormatter()
        lesson["plannedStart"] = date.string(from: lessonInstant.addingTimeInterval(-30))
        lesson["actualStart"] = lesson["plannedStart"]
        lesson["plannedEnd"] = date.string(from: lessonInstant.addingTimeInterval(3_000))
        return try JSONDecoder().decode(SchoolLesson.self, from: JSONSerialization.data(withJSONObject: lesson))
    }

    private struct EmptyPage: Encodable { let items: [String] = [] }
    private struct Envelope<Value: Encodable>: Encodable {
        let data: Value
        let requestId = UUID()
        let serverTime = SchoolVisualData.time
    }
    private func json<Value: Encodable>(_ value: Value, at url: URL, requiredNulls: [String] = []) throws -> SchoolHTTPResponse {
        var data = try JSONEncoder().encode(Envelope(data: value))
        if !requiredNulls.isEmpty {
            var envelope = try JSONSerialization.jsonObject(with: data) as! [String: Any]
            var payload = envelope["data"] as! [String: Any]
            for key in requiredNulls where payload[key] == nil { payload[key] = NSNull() }
            envelope["data"] = payload
            data = try JSONSerialization.data(withJSONObject: envelope)
        }
        return .init(data: data, status: 200, url: url, contentType: "application/json")
    }
    private func problem(_ code: String, status: Int, at url: URL) -> SchoolHTTPResponse {
        .init(data: Data("{\"code\":\"\(code)\"}".utf8), status: status, url: url, contentType: "application/problem+json")
    }
}
#endif
