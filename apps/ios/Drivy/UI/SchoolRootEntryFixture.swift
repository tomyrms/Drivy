#if DEBUG && targetEnvironment(simulator)
import Foundation
import UIKit
@preconcurrency import AppAuth

/// Opt-in UI fixture for the real application root, identity restoration and foreground callback.
/// Only the identity provider and school responses are synthetic. It never opens a network connection.
@MainActor final class SchoolRootEntryFixture: NSObject {
    private enum Scenario: String {
        case staff = "draft-to-staff", administration = "draft-to-administration"
        /// « J’ai un code » with an existing account: the first opening response is lost, only its operation may be resent.
        case opening = "opening-existing-account"
        /// Same server, an account created with the code and no school yet.
        case openingNewAccount = "opening-new-account"
        /// #505 : signed out; the account's provisional password is refused by the password grant as « not fully set up »,
        /// a wrong one stays « incorrect », and the provider's page (synthetic) finishes the step and signs in.
        case accountSetup = "account-setup"
    }
    static let current: SchoolRootEntryFixture? = {
        guard let value = ProcessInfo.processInfo.environment["DRIVY_ROOT_ENTRY_SCENARIO"] else { return nil }
        guard let scenario = Scenario(rawValue: value) else {
            preconditionFailure("Unknown root entry fixture scenario.")
        }
        precondition(ProcessInfo.processInfo.environment["DRIVY_VISUAL_SCREEN"] == nil,
                     "Root entry tests must use the real application root.")
        return SchoolRootEntryFixture(scenario: scenario)
    }()

    let configuration = AppConfiguration(apiBaseURL: URL(string: "https://root-entry.example.invalid")!,
        issuer: URL(string: "https://identity.example.invalid/realms/fixture")!,
        clientID: "root-entry-fixture", redirectURL: AppConfiguration.callback)
    private let scenario: Scenario
    /// The opening scenario survives an app restart within one test run; the other scenarios live in memory only.
    private let openingRun: RootEntryOpeningRun?
    /// The account-setup scenario's provisional password: the test run's random value, never a value written in the repository.
    private let provisional: String?
    // A fresh membership avoids the real seven-day welcome deferral from a previous UI test.
    private let membershipID = UUID()
    private let personID = UUID()
    private let schoolID = UUID()
    private let policyID = UUID()
    private let onboardingID = UUID()
    private var activated = false
    private let date = "2026-01-01T00:00:00Z"

    private init(scenario: Scenario) {
        self.scenario = scenario
        if scenario == .opening || scenario == .openingNewAccount {
            guard let run = ProcessInfo.processInfo.environment["DRIVY_ROOT_ENTRY_RUN"], UUID(uuidString: run) != nil else {
                preconditionFailure("The opening scenario needs its run identifier.")
            }
            openingRun = RootEntryOpeningRun(run: run, hasExistingSchool: scenario == .opening)
        } else {
            openingRun = nil
        }
        if scenario == .accountSetup {
            guard let run = ProcessInfo.processInfo.environment["DRIVY_ROOT_ENTRY_RUN"], UUID(uuidString: run) != nil else {
                preconditionFailure("The account setup scenario needs its run identifier.")
            }
            provisional = run
        } else {
            provisional = nil
        }
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(enteredBackground),
            name: UIApplication.didEnterBackgroundNotification, object: nil)
    }

    /// Simulates a server change while the user is outside the app. No workspace refresh is called here.
    @objc private func enteredBackground() { activated = true }

    func makeAppLock() -> AppLock {
        let store = UserDefaults(suiteName: "drivy.root-entry-fixture.\(openingRun?.run ?? membershipID.uuidString)")!
        let lock = AppLock(store: store)
        lock.answerOffer(enable: false)
        return lock
    }

    func makeIdentity() -> IdentitySession {
        if let provisional {
            // Signed out; the provider's page answers only for the e-mail typed in the app (its login hint).
            return IdentitySession(configuration: configuration, vault: RootEntryIdentityVault(),
                authorizer: RootEntryIdentityAuthorizer(hosted: { [unowned self] hint in
                    precondition(hint == RootEntryPasswordAuthorizer.email, "The provider's page must be hinted with the typed e-mail.")
                    return self.syntheticState()
                }),
                passwordAuthorizer: RootEntryPasswordAuthorizer(provisional: provisional) { [unowned self] in self.syntheticState() })
        }
        if let openingRun {
            // Signed out on the first launch; the password sign-in is stored and restored on the next one.
            return IdentitySession(configuration: configuration, vault: RootEntryIdentityVault(openingRun),
                                   authorizer: RootEntryIdentityAuthorizer(),
                                   passwordAuthorizer: RootEntryPasswordAuthorizer { [unowned self] in self.syntheticState() })
        }
        guard let encoded = try? StoredIdentity.encode(syntheticState(), configuration: configuration) else {
            preconditionFailure("Invalid fixture identity archive.")
        }
        return IdentitySession(configuration: configuration, vault: RootEntryIdentityVault(encoded),
                               authorizer: RootEntryIdentityAuthorizer())
    }

    private func syntheticState() -> OIDAuthState {
        let service = OIDServiceConfiguration(
            authorizationEndpoint: URL(string: "https://identity.example.invalid/authorize")!,
            tokenEndpoint: URL(string: "https://identity.example.invalid/token")!, issuer: configuration.issuer)
        let request = OIDCPolicy.request(service: service, configuration: configuration)
        let response = OIDAuthorizationResponse(request: request,
            parameters: ["code": "synthetic-test-code" as NSString, "state": (request.state ?? "") as NSString])
        guard let exchange = response.tokenExchangeRequest() else { preconditionFailure("Invalid fixture identity request.") }
        let token = OIDTokenResponse(request: exchange, parameters: [
            "access_token": "synthetic-test-access" as NSString,
            "refresh_token": "synthetic-test-refresh" as NSString,
            "token_type": "Bearer" as NSString, "expires_in": NSNumber(value: 3600)
        ])
        return OIDAuthState(authorizationResponse: response, tokenResponse: token)
    }

    func send(_ request: URLRequest) throws -> SchoolHTTPResponse {
        guard let url = request.url, url.scheme == "https", url.host == configuration.apiBaseURL.host else {
            preconditionFailure("The root entry fixture forbids external requests.")
        }
        let path = url.path.lowercased()
        guard request.httpMethod == "GET" else {
            guard let openingRun else { preconditionFailure("The root entry fixture forbids business mutations.") }
            return try post(request, path: path, url: url, run: openingRun)
        }
        if path == "/v1/me" { return try response(person, url: url) }
        for (details, membershipID) in schools {
            let schoolPath = "/v1/schools/\(details.schoolId.uuidString.lowercased())"
            guard path == schoolPath || path.hasPrefix(schoolPath + "/") else { continue }
            return try schoolRead(String(path.dropFirst(schoolPath.count)), url: url, school: details, membershipID: membershipID)
        }
        // Unsupported optional reads fail closed; they never fall through to the real URLSession.
        throw SchoolAPIError.invalidResponse
    }

    private func schoolRead(_ resource: String, url: URL, school: SchoolDetails, membershipID: UUID) throws -> SchoolHTTPResponse {
        switch resource {
        case "":
            return try response(school, url: url, requiredNulls: ["contactPhone", "logoAssetId"])
        case "/learners":
            return try response(SchoolPage<SchoolLearner>(items: [], nextCursor: nil), url: url, requiredNulls: ["nextCursor"])
        case "/lessons":
            return try response(SchoolPage<SchoolLesson>(items: [], nextCursor: nil), url: url, requiredNulls: ["nextCursor"])
        case "/profile-field-policies":
            return try response(SchoolPage(items: [policy(school: school.schoolId, approvedBy: membershipID)], nextCursor: nil),
                                url: url, requiredNulls: ["nextCursor"])
        case "/my-onboarding":
            // An early AP172 read is a test failure even if a later guard would hide its result.
            precondition(activated && scenario == .staff, "Personal onboarding was requested before an eligible active entry.")
            let kind = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "kind" }?.value
            precondition(kind == "STAFF", "The root entry fixture expected staff onboarding.")
            return try response(onboarding, url: url, requiredNulls: ["returnDestinationKey", "returnResourceId"])
        case "/data-policy":
            return try response(notice(school: school.schoolId, approvedBy: membershipID), url: url)
        default:
            throw SchoolAPIError.invalidResponse
        }
    }

    /// Code preview and school opening only. Any other write (an account creation, a second opening) stops the test.
    private func post(_ request: URLRequest, path: String, url: URL, run: RootEntryOpeningRun) throws -> SchoolHTTPResponse {
        precondition(request.httpMethod == "POST", "The opening fixture only accepts its two commands.")
        let body = request.httpBody ?? Data()
        switch path {
        case "/v1/access-codes/preview":
            struct Preview: Decodable { let code: String }
            let preview = try JSONDecoder().decode(Preview.self, from: body)
            precondition(SchoolInvitationCode.normalized(preview.code) == RootEntryOpeningRun.code, "Unexpected opening code.")
            return try json(["kind": "SCHOOL_OPENING", "schoolName": NSNull(), "expiresAt": "2099-01-01T00:00:00Z"],
                            status: 200, url: url)
        case "/v1/school-openings":
            precondition(request.value(forHTTPHeaderField: "Authorization") == "Bearer synthetic-test-access",
                         "A school opening must carry the signed-in identity.")
            let command = try JSONDecoder().decode(SchoolOpeningCommand.self, from: body)
            let key = request.value(forHTTPHeaderField: "Idempotency-Key")
            precondition(SchoolInvitationCode.normalized(command.token) == RootEntryOpeningRun.code, "Unexpected opening code.")
            precondition(key == command.operationId.uuidString.lowercased(), "The idempotency key must be the operation.")
            guard let opened = run.opened else {
                // The server writes the school, then the response is lost on the way back.
                run.open(operation: command.operationId, schoolName: command.schoolName, instructs: command.instructs)
                throw URLError(.networkConnectionLost)
            }
            // A second school or a second opening from the same code would be a duplicate: only a replay is allowed.
            precondition(opened.operation == command.operationId, "Only the lost operation may be resent.")
            return try json(["schoolId": run.createdSchoolID.uuidString, "schoolName": opened.schoolName, "status": "DRAFT",
                             "membershipId": run.createdMembershipID.uuidString, "roles": opened.roles],
                            status: 201, url: url)
        case "/v1/accounts":
            // A new account only: an existing one never goes through account creation.
            precondition(!run.hasExistingSchool, "The existing account must sign in, not create an account.")
            struct Account: Decodable { let code: String; let firstName: String; let lastName: String; let email: String }
            let account = try JSONDecoder().decode(Account.self, from: body)
            precondition(SchoolInvitationCode.normalized(account.code) == RootEntryOpeningRun.code, "Unexpected opening code.")
            precondition(account.email == RootEntryPasswordAuthorizer.email && !account.firstName.isEmpty && !account.lastName.isEmpty,
                         "Unexpected account fields.")
            return try json(["kind": "SCHOOL_OPENING"], status: 201, url: url)
        default:
            preconditionFailure("The opening fixture forbids this command.")
        }
    }

    private var schools: [(SchoolDetails, UUID)] {
        guard let openingRun else { return [(school, membershipID)] }
        var schools = openingRun.hasExistingSchool
            ? [(details(openingRun.existingSchoolID, name: RootEntryOpeningRun.existingSchoolName, status: "ACTIVE"),
                openingRun.existingMembershipID)] : []
        if let opened = openingRun.opened {
            schools.append((details(openingRun.createdSchoolID, name: opened.schoolName, status: "DRAFT"), openingRun.createdMembershipID))
        }
        return schools
    }
    private var memberships: [SchoolMembership] {
        guard let openingRun else {
            return [.init(membershipId: membershipID, schoolId: schoolID, schoolName: "École exemple",
                          roles: activated && scenario == .administration ? ["ADMIN"] : ["ADMIN", "INSTRUCTOR"], grants: [],
                          accessEpoch: activated && scenario == .administration ? 2 : 1)]
        }
        var memberships = openingRun.hasExistingSchool
            ? [SchoolMembership(membershipId: openingRun.existingMembershipID, schoolId: openingRun.existingSchoolID,
                                schoolName: RootEntryOpeningRun.existingSchoolName, roles: ["ADMIN"], grants: [], accessEpoch: 1)] : []
        if let opened = openingRun.opened {
            memberships.append(.init(membershipId: openingRun.createdMembershipID, schoolId: openingRun.createdSchoolID,
                                     schoolName: opened.schoolName, roles: opened.roles, grants: [], accessEpoch: 1))
        }
        return memberships
    }
    private var person: SchoolPerson {
        .init(personId: openingRun?.personID ?? personID, version: 1, displayName: "Responsable exemple", locale: "fr",
              memberships: memberships)
    }
    private var school: SchoolDetails {
        details(schoolID, name: "École exemple", status: activated ? "ACTIVE" : "DRAFT", version: activated ? 2 : 1)
    }
    private func details(_ id: UUID, name: String, status: String, version: Int = 1) -> SchoolDetails {
        .init(id: id, schoolId: id, version: version, name: name, timeZone: "Europe/Zurich",
              status: status, contactEmail: "contact@example.invalid", contactPhone: nil, logoAssetId: nil,
              modules: .init(gpsEnabled: false, packsEnabled: false, collectiveCoursesEnabled: false, courseOffersVisibleByDefault: false),
              configurationVersion: 1)
    }
    private func policy(school: UUID, approvedBy membership: UUID) -> SchoolProfilePolicy {
        .init(id: policyID, schoolId: school, version: 1, status: "PUBLISHED", effectiveFrom: date,
              fields: [.init(field: .firstName, requirement: .required, stage: .join, purposeCode: .identification,
                             explanation: "Identifier le dossier scolaire."),
                       .init(field: .lastName, requirement: .required, stage: .join, purposeCode: .identification,
                             explanation: "Identifier le dossier scolaire.")],
              noticeVersionId: policyID, approvedByMembershipId: membership)
    }
    private func notice(school: UUID, approvedBy membership: UUID) -> SchoolDataPolicy {
        .init(id: policyID, schoolId: school, version: 1, status: "APPROVED",
              noticeText: "Notice fictive de l’école exemple.", retentionText: "Durée fictive définie par l’école.",
              contactEmail: "contact@example.invalid", approvedAt: date, approvedByMembershipId: membership, noticeVersionId: policyID)
    }
    private var onboarding: SchoolOnboarding {
        .init(id: onboardingID, schoolId: schoolID, version: 1, personId: personID, membershipId: membershipID,
              kind: .staff, status: "IN_PROGRESS", currentStep: .identity, skippedOptionalSteps: [], policyVersionId: policyID,
              lastSavedAt: date, pendingActions: [], returnDestinationKey: nil, returnResourceId: nil)
    }
    private struct Envelope<Value: Codable>: Codable {
        let data: Value
        let requestId: UUID
        let serverTime: String
    }
    private func response<Value: Codable>(_ value: Value, url: URL, requiredNulls: [String] = []) throws -> SchoolHTTPResponse {
        let encoded = try JSONEncoder().encode(Envelope(data: value, requestId: UUID(), serverTime: date))
        guard var envelope = try JSONSerialization.jsonObject(with: encoded) as? [String: Any],
              var payload = envelope["data"] as? [String: Any] else {
            preconditionFailure("Invalid root entry fixture payload.")
        }
        // The read contract requires these keys even when null; synthesized Encodable omits nil properties.
        for key in requiredNulls where payload[key] == nil { payload[key] = NSNull() }
        envelope["data"] = payload
        let data = try JSONSerialization.data(withJSONObject: envelope)
        // Exercise the actual DTO decoder before handing the response to its client.
        guard (try? JSONDecoder().decode(Envelope<Value>.self, from: data)) != nil else {
            preconditionFailure("The root entry fixture does not satisfy its response contract.")
        }
        return .init(data: data, status: 200, url: url, contentType: "application/json")
    }
    /// Command responses, decoded by their real clients only (their DTOs are not encodable).
    private func json(_ payload: [String: Any], status: Int, url: URL) throws -> SchoolHTTPResponse {
        let data = try JSONSerialization.data(withJSONObject: ["data": payload, "requestId": UUID().uuidString, "serverTime": date])
        return .init(data: data, status: status, url: url, contentType: "application/json")
    }
}

/// Server side of the opening scenario for one test run: the created school and its operation outlive an app restart.
@MainActor private final class RootEntryOpeningRun {
    static let code = "K7PQM2XR"
    static let existingSchoolName = "École du centre"
    struct Opened { let operation: UUID; let schoolName: String; let roles: [String] }
    let run: String
    let personID: UUID
    let existingSchoolID: UUID
    let existingMembershipID: UUID
    let createdSchoolID: UUID
    let createdMembershipID: UUID
    private let store: UserDefaults

    /// The existing account is already ADMIN of another active school; the new account has no school at all.
    let hasExistingSchool: Bool

    init(run: String, hasExistingSchool: Bool) {
        self.run = run
        self.hasExistingSchool = hasExistingSchool
        let store = UserDefaults(suiteName: "drivy.root-entry-fixture.opening.\(run)")!
        func stable(_ key: String) -> UUID {
            if let value = store.string(forKey: key), let id = UUID(uuidString: value) { return id }
            let id = UUID()
            store.set(id.uuidString, forKey: key)
            return id
        }
        self.store = store
        personID = stable("person"); existingSchoolID = stable("existing-school"); existingMembershipID = stable("existing-membership")
        createdSchoolID = stable("created-school"); createdMembershipID = stable("created-membership")
    }

    var opened: Opened? {
        guard let operation = store.string(forKey: "operation").flatMap(UUID.init(uuidString:)),
              let schoolName = store.string(forKey: "school-name"), let roles = store.stringArray(forKey: "roles") else { return nil }
        return Opened(operation: operation, schoolName: schoolName, roles: roles)
    }

    func open(operation: UUID, schoolName: String, instructs: Bool) {
        store.set(schoolName, forKey: "school-name")
        store.set(instructs ? ["ADMIN", "INSTRUCTOR"] : ["ADMIN"], forKey: "roles")
        store.set(operation.uuidString, forKey: "operation")
    }

    var identity: Data? {
        get { store.data(forKey: "identity") }
        set { store.set(newValue, forKey: "identity") }
    }
}

@MainActor private final class RootEntryIdentityVault: IdentityVault {
    private var data: Data?
    private let run: RootEntryOpeningRun?
    init() { data = nil; run = nil }
    init(_ data: Data) { self.data = data; run = nil }
    init(_ run: RootEntryOpeningRun) { data = run.identity; self.run = run }
    func read() throws -> Data? { data }
    func write(_ value: Data) throws { data = value; run?.identity = value }
    func clear() throws { data = nil; run?.identity = nil }
}

@MainActor private final class RootEntryIdentityAuthorizer: IdentityAuthorizing {
    /// The provider's own page, finished at once: only the account-setup scenario opens it.
    private let hosted: (@MainActor (String?) -> OIDAuthState)?
    init(hosted: (@MainActor (String?) -> OIDAuthState)? = nil) { self.hosted = hosted }
    func authorize(configuration: AppConfiguration, presenting: UIViewController) async throws -> OIDAuthState {
        preconditionFailure("The root entry fixture must restore its memory-only identity.")
    }
    func authorize(configuration: AppConfiguration, presenting: UIViewController, loginHint: String?) async throws -> OIDAuthState {
        guard let hosted else { preconditionFailure("Only the account setup scenario opens the provider's page.") }
        return hosted(loginHint)
    }
    func freshToken(for state: OIDAuthState) async throws -> String { "synthetic-test-access" }
    func cancel() {}
    func handleRedirect(_ url: URL) -> Bool { false }
}

/// The app's own sign-in form, answered by the fixture provider for its single synthetic account.
@MainActor private final class RootEntryPasswordAuthorizer: PasswordAuthorizing {
    static let email = "responsable@example.invalid"
    private let state: @MainActor () -> OIDAuthState
    /// Set for the account-setup scenario: the right password is accepted but the account has a step to do first,
    /// as Keycloak answers it; any other password is refused.
    private let provisional: String?
    init(provisional: String? = nil, state: @escaping @MainActor () -> OIDAuthState) { self.provisional = provisional; self.state = state }
    func signIn(email: String, password: String, configuration: AppConfiguration) async throws -> OIDAuthState {
        guard email.lowercased() == Self.email, !password.isEmpty else { throw IdentityFailure.invalidCredentials }
        if let provisional {
            throw password == provisional ? IdentityFailure.accountSetupRequired : IdentityFailure.invalidCredentials
        }
        return state()
    }
}
#endif
