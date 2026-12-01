import Foundation
import Testing
import UIKit
@preconcurrency import AppAuth
@testable import Drivy

/// Connexion par le formulaire de l’app et « J’ai un code » : aucun appel réseau, des fournisseurs simulés.
@MainActor
struct NativeAccountTests {
    private let configuration = AppConfiguration(apiBaseURL: URL(string: "https://drivy.example.test")!,
        issuer: URL(string: "https://drivy.example.test/identity/realms/drivy")!, clientID: "drivy-apple", redirectURL: AppConfiguration.callback)

    @Test func passwordSignInIsDurableBeforeBeingAnnounced() async throws {
        let vault = MemoryVault()
        let password = PasswordStub(state: try passwordState(configuration))
        let session = IdentitySession(configuration: configuration, vault: vault, authorizer: UnusedAuthorizer(), passwordAuthorizer: password)
        let connected = await session.signIn(email: "  camille@example.test ", password: "secret-value")
        #expect(connected)
        #expect(session.isAuthenticated)
        #expect(vault.data != nil)
        #expect(password.lastEmail == "camille@example.test")
        // La session rangée se relit comme une connexion par navigateur.
        let restored = try StoredIdentity.decode(try #require(vault.data), configuration: configuration)
        #expect(restored.isAuthorized)
    }

    @Test func refusedCredentialsSayItWithoutDetailAndKeepNothing() async {
        let vault = MemoryVault()
        let password = PasswordStub(state: nil, failure: IdentityFailure.invalidCredentials)
        let session = IdentitySession(configuration: configuration, vault: vault, authorizer: UnusedAuthorizer(), passwordAuthorizer: password)
        let connected = await session.signIn(email: "camille@example.test", password: "wrong")
        #expect(!connected)
        #expect(!session.isAuthenticated)
        #expect(vault.data == nil)
        #expect(session.errorMessage == "E-mail ou mot de passe incorrect.")
        #expect(session.signInFailure == .invalidCredentials)
        session.clearError()
        #expect(session.errorMessage == nil)
        #expect(session.signInFailure == nil)
    }

    @Test func onlyInvalidGrantIsPresentedAsRefusedCredentials() {
        let refused = oauthError("invalid_grant", status: 400)
        let network = NSError(domain: OIDGeneralErrorDomain, code: OIDErrorCode.networkError.rawValue)
        #expect(AppAuthPasswordAuthorization.failure(refused) == .invalidCredentials)
        #expect(AppAuthPasswordAuthorization.failure(network) == .unavailable)
        #expect(AppAuthPasswordAuthorization.failure(nil) == .unavailable)
        #expect(AppAuthPasswordAuthorization.failure(NSError(domain: OIDOAuthTokenErrorDomain, code: -10)) == .unavailable)
        #expect(AppAuthPasswordAuthorization.failure(oauthError("server_error", status: 400)) == .unavailable)
        #expect(AppAuthPasswordAuthorization.failure(oauthError("temporarily_unavailable", status: 400)) == .unavailable)
        #expect(AppAuthPasswordAuthorization.failure(oauthError("invalid_client", status: 401)) == .invalidProvider)
        #expect(AppAuthPasswordAuthorization.failure(oauthError("unauthorized_client", status: 400)) == .invalidProvider)
    }

    /// #505 : Keycloak refuse le password grant d’un compte à finaliser par `invalid_grant` + « Account is not fully set up »,
    /// après avoir vérifié le mot de passe ; tout autre `invalid_grant` reste « incorrect », comme sur le web (#501).
    @Test func anAccountWithAPendingStepIsNotPresentedAsRefusedCredentials() {
        #expect(AppAuthPasswordAuthorization.failure(oauthError("invalid_grant", status: 400, description: "Account is not fully set up"))
            == .accountSetupRequired)
        #expect(AppAuthPasswordAuthorization.failure(oauthError("invalid_grant", status: 400, description: "ACCOUNT IS NOT FULLY SET UP"))
            == .accountSetupRequired)
        #expect(AppAuthPasswordAuthorization.failure(oauthError("invalid_grant", status: 400, description: "Invalid user credentials"))
            == .invalidCredentials)
        #expect(AppAuthPasswordAuthorization.failure(oauthError("invalid_grant", status: 400, description: nil)) == .invalidCredentials)
        #expect(AppAuthPasswordAuthorization.failure(oauthError("invalid_grant", status: 400, description: "Account disabled"))
            == .invalidCredentials)
        // Le transport garde la priorité, et le libellé ne compte que pour `invalid_grant`.
        #expect(AppAuthPasswordAuthorization.failure(oauthError("invalid_grant", status: 429, description: "Account is not fully set up"))
            == .attempts)
        #expect(AppAuthPasswordAuthorization.failure(oauthError("server_error", status: 400, description: "Account is not fully set up"))
            == .unavailable)
        #expect(IdentityFailure.accountSetupRequired.localizedDescription
            == "Finalise ton compte : une étape t’attend, par exemple choisir ton propre mot de passe.")
        #expect(!IdentityFailure.accountSetupRequired.localizedDescription.contains("incorrect"))
    }

    @Test func anAccountWithAPendingStepKeepsNothingAndSaysWhatRemains() async {
        let vault = MemoryVault()
        let session = IdentitySession(configuration: configuration, vault: vault, authorizer: UnusedAuthorizer(),
            passwordAuthorizer: PasswordStub(state: nil, failure: IdentityFailure.accountSetupRequired))
        let connected = await session.signIn(email: "camille@example.test", password: UUID().uuidString)
        #expect(!connected && !session.isAuthenticated)
        #expect(vault.data == nil)
        #expect(session.signInFailure == .accountSetupRequired)
        #expect(session.errorMessage == IdentityFailure.accountSetupRequired.localizedDescription)
    }

    /// La page du fournisseur reçoit l’e-mail seul ; la session n’est annoncée connectée qu’une fois rangée.
    @Test func continuingTheAccountSetupSignsInThroughTheProviderPageWithTheEmailOnly() async throws {
        let vault = MemoryVault()
        let hosted = HostedStub(result: .success(try passwordState(configuration)))
        let session = IdentitySession(configuration: configuration, vault: vault, authorizer: hosted,
            passwordAuthorizer: PasswordStub(state: nil, failure: IdentityFailure.accountSetupRequired))
        _ = await session.signIn(email: "camille@example.test", password: UUID().uuidString)
        let connected = await session.continueAccountSetup(presenting: UIViewController(), email: " camille@example.test ")
        #expect(connected && session.isAuthenticated)
        #expect(vault.data != nil)
        #expect(hosted.hints == ["camille@example.test"])
        #expect(session.errorMessage == nil && session.signInFailure == nil)
    }

    /// Page fermée avant la fin : l’étape reste à finir, « Continuer » reste proposé. La connexion par navigateur
    /// ordinaire, elle, ne dit rien d’une page fermée.
    @Test func closingTheProviderPageKeepsTheStepToFinish() async {
        let vault = MemoryVault()
        let session = IdentitySession(configuration: configuration, vault: vault,
                                      authorizer: HostedStub(result: .failure(CancellationError())))
        let connected = await session.continueAccountSetup(presenting: UIViewController(), email: "camille@example.test")
        #expect(!connected && !session.isAuthenticated && vault.data == nil)
        #expect(session.signInFailure == .accountSetupRequired)
        #expect(session.errorMessage == IdentityFailure.accountSetupRequired.localizedDescription)

        session.clearError()
        await session.signIn(presenting: UIViewController())
        #expect(session.signInFailure == nil && session.errorMessage == nil)

        let failing = IdentitySession(configuration: configuration, vault: MemoryVault(),
                                      authorizer: HostedStub(result: .failure(IdentityFailure.unavailable)))
        let failed = await failing.continueAccountSetup(presenting: UIViewController(), email: "camille@example.test")
        #expect(!failed)
        #expect(failing.signInFailure == .unavailable)
        #expect(failing.errorMessage == IdentityFailure.unavailable.localizedDescription)
    }

    @Test func theProviderPageIsHintedWithTheEmailAndNeverReceivesAPassword() {
        let service = OIDServiceConfiguration(authorizationEndpoint: URL(string: "https://drivy.example.test/identity/realms/drivy/auth")!,
            tokenEndpoint: URL(string: "https://drivy.example.test/identity/realms/drivy/token")!, issuer: configuration.issuer)
        let hinted = OIDCPolicy.request(service: service, configuration: configuration, loginHint: " camille@example.test ")
        #expect(hinted.additionalParameters == ["login_hint": "camille@example.test"])
        #expect(hinted.codeChallengeMethod == OIDOAuthorizationRequestCodeChallengeMethodS256)
        // AppAuth rend un dictionnaire vide quand aucun paramètre ne s’ajoute.
        #expect(OIDCPolicy.request(service: service, configuration: configuration).additionalParameters?.isEmpty ?? true)
        #expect(OIDCPolicy.request(service: service, configuration: configuration, loginHint: "  ").additionalParameters?.isEmpty ?? true)
        let tooLong = String(repeating: "a", count: 321)
        #expect(OIDCPolicy.request(service: service, configuration: configuration, loginHint: tooLong).additionalParameters?.isEmpty ?? true)
        let fresh = OIDCPolicy.request(service: service, configuration: configuration, reauthentication: true)
        #expect(fresh.additionalParameters == ["prompt": "login", "max_age": "0"])
    }

    /// Avec un code : l’étape à finir garde le code et la destination ; « Continuer » ouvre la page de l’école,
    /// efface le mot de passe saisi et poursuit comme une connexion par le formulaire.
    @Test(arguments: [SchoolAccessKind.learnerInvitation, .schoolOpening])
    func anAccountWithAPendingStepKeepsTheCodeAndContinuesAfterTheProviderPage(kind: SchoolAccessKind) async throws {
        let transport = AccessPreviewTransport(kind: kind)
        let hosted = HostedStub(result: .success(try passwordState(configuration)))
        let identity = IdentitySession(configuration: configuration, vault: MemoryVault(), authorizer: hosted,
            passwordAuthorizer: PasswordStub(state: nil, failure: IdentityFailure.accountSetupRequired))
        let model = SchoolAccessWorkspace(client: SchoolAccountClient(configuration: configuration, transport: transport), identity: identity)
        model.codeText = "K7Q4-MX2P"
        await model.continueWithExistingAccount()
        model.email = " camille@example.test "
        model.password = UUID().uuidString
        await model.signIn()
        #expect(model.accountSetupRequired && !model.credentialsRejected)
        #expect(model.errorMessage == IdentityFailure.accountSetupRequired.localizedDescription)
        #expect(!model.isFinished && model.outcome == nil)
        #expect(model.step == .signIn && model.input == .code("K7Q4-MX2P"))
        #expect(identity.errorMessage == nil && identity.signInFailure == nil)

        await model.continueAccountSetup(presenting: UIViewController())
        #expect(hosted.hints == ["camille@example.test"])
        #expect(model.isFinished && model.password.isEmpty && !model.accountSetupRequired)
        #expect(model.outcome == SchoolAccessOutcome(input: .code("K7Q4-MX2P"), kind: kind,
            displayName: nil, email: "camille@example.test"))
    }

    @Test func editingTheCredentialsOrClosingTheProviderPageAfterAPendingStep() async throws {
        let hosted = HostedStub(result: .failure(CancellationError()))
        let identity = IdentitySession(configuration: configuration, vault: MemoryVault(), authorizer: hosted,
            passwordAuthorizer: PasswordStub(state: nil, failure: IdentityFailure.accountSetupRequired))
        let model = SchoolAccessWorkspace(client: SchoolAccountClient(configuration: configuration), identity: identity)
        model.show(.signIn); model.email = "camille@example.test"; model.password = UUID().uuidString
        await model.signIn()
        #expect(model.accountSetupRequired)

        // Page fermée : l’étape reste à finir, sans mot de passe gardé.
        await model.continueAccountSetup(presenting: UIViewController())
        #expect(model.accountSetupRequired && !model.isFinished && model.password.isEmpty)
        #expect(model.errorMessage == IdentityFailure.accountSetupRequired.localizedDescription)

        // Une autre saisie redemande la connexion.
        model.email = "new@example.test"
        model.credentialsDidChange()
        #expect(!model.accountSetupRequired && model.errorMessage == nil)
        await model.continueAccountSetup(presenting: UIViewController())
        #expect(hosted.hints.count == 1)
    }

    @Test func rateLimitsAndServerFailuresTakePrecedenceOverAnOAuthBody() {
        #expect(AppAuthPasswordAuthorization.failure(oauthError("invalid_grant", status: 429)) == .attempts)
        #expect(AppAuthPasswordAuthorization.failure(oauthError("invalid_grant", status: 408)) == .unavailable)
        #expect(AppAuthPasswordAuthorization.failure(oauthError("invalid_grant", status: 503)) == .unavailable)
        let rateLimit = NSError(domain: OIDHTTPErrorDomain, code: 429)
        let discovery = NSError(domain: OIDGeneralErrorDomain, code: OIDErrorCode.networkError.rawValue,
                               userInfo: [NSUnderlyingErrorKey: rateLimit])
        #expect(AppAuthPasswordAuthorization.failure(discovery) == .attempts)
        #expect(AppAuthPasswordAuthorization.failure(URLError(.timedOut)) == .unavailable)
        #expect(AppAuthPasswordAuthorization.failure(URLError(.notConnectedToInternet)) == .unavailable)
    }

    @Test func credentialDescriptionsNeverDriveFailureClassification() {
        let error = NSError(domain: OIDOAuthTokenErrorDomain, code: -10,
            userInfo: [NSLocalizedDescriptionKey: "invalid_grant private-provider-detail"])
        #expect(AppAuthPasswordAuthorization.failure(error) == .unavailable)
        #expect(AppAuthPasswordAuthorization.failure(oauthError("unrecognized_private_value", status: 400)) == .unavailable)
    }

    @Test func signInValidationKeepsTheExistingPermissiveAddressRule() {
        #expect(!SchoolSignInValidation.canSubmit(email: "  ", password: "test"))
        #expect(!SchoolSignInValidation.canSubmit(email: "camille", password: "test"))
        #expect(!SchoolSignInValidation.canSubmit(email: "camille@example.test", password: ""))
        // Aucune regex ni longueur de mot de passe supplémentaire pour les comptes existants.
        #expect(SchoolSignInValidation.canSubmit(email: " prénom+tag@localhost ", password: "x"))
        #expect(SchoolSignInValidation.canSubmit(email: "a@", password: "x"))
    }

    @Test func invitationSignInKeepsServiceFailuresWhileEditingCredentials() async throws {
        for failure in [IdentityFailure.unavailable, .attempts, .invalidProvider, .invalidCredentials] {
            let identity = IdentitySession(configuration: configuration, vault: MemoryVault(), authorizer: UnusedAuthorizer(),
                                           passwordAuthorizer: PasswordStub(state: nil, failure: failure))
            let model = SchoolAccessWorkspace(client: SchoolAccountClient(configuration: configuration), identity: identity)
            model.show(.signIn); model.email = "camille@example.test"; model.password = "synthetic-password"
            await model.signIn()
            #expect(!model.isFinished && model.outcome == nil)
            #expect(model.credentialsRejected == (failure == .invalidCredentials))
            model.email = "new@example.test"
            model.credentialsDidChange()
            #expect(model.errorMessage == (failure == .invalidCredentials ? nil : failure.localizedDescription))
            #expect(identity.errorMessage == nil && identity.signInFailure == nil)
        }
    }

    @Test func accessInputReadsCodesAndLinksOfThisOriginOnly() {
        #expect(SchoolAccessInput.parse(" k7q4 mx2p ", configuration: configuration) == .code("K7Q4-MX2P"))
        #expect(SchoolAccessInput.parse("https://drivy.example.test/app/ouvrir#token=K7Q4-MX2P", configuration: configuration) == .openingLink("K7Q4-MX2P"))
        let token = String(repeating: "a", count: 42) + "A"
        #expect(SchoolAccessInput.parse("https://drivy.example.test/app/invitation#token=\(token)", configuration: configuration) == .invitationLink(token))
        #expect(SchoolAccessInput.parse("https://other.example.test/app/ouvrir#token=K7Q4-MX2P", configuration: configuration) == nil)
        #expect(SchoolAccessInput.parse("http://drivy.example.test/app/ouvrir#token=K7Q4-MX2P", configuration: configuration) == nil)
        #expect(SchoolAccessInput.parse("K7Q4-MX21", configuration: configuration) == nil)
        #expect(SchoolAccessInput.code("K7Q4-MX2P").secret == "K7Q4-MX2P")
    }

    @Test func accountFailuresAreToldInPlainWords() {
        #expect(SchoolAccountClient.failure(404, code: "ACCESS_CODE_INVALID") == .invalidCode)
        #expect(SchoolAccountClient.failure(409, code: "ACCOUNT_EXISTS") == .accountExists)
        #expect(SchoolAccountClient.failure(400, code: "ACCOUNT_PASSWORD_REJECTED") == .passwordRejected)
        #expect(SchoolAccountClient.failure(429, code: "ACCESS_CODE_ATTEMPTS") == .attempts)
        #expect(SchoolAccountClient.failure(503, code: "ACCOUNT_CREATION_UNAVAILABLE") == .unavailable)
        #expect(SchoolAccountClient.failure(400, code: "INVALID_REQUEST") == .invalidRequest)
    }

    @Test func openingCommandSendsAnExplicitNullPhone() throws {
        let command = SchoolOpeningCommand(operationId: UUID(), token: "K7Q4-MX2P", schoolName: "École", displayName: "Camille",
                                           contactEmail: "ecole@example.test", contactPhone: nil, timeZone: "Europe/Zurich", instructs: true)
        let json = try #require(String(data: try JSONEncoder().encode(command), encoding: .utf8))
        #expect(json.contains("\"contactPhone\":null"))
    }

    @Test func openingUsesTheKnownAccountNameWithoutSplittingOrReplacingItsCreationName() {
        #expect(SchoolOpeningWorkspace.prefilledDisplayName(accountCreationName: " Camille Anne De la Tour-Roux ",
            knownPersonName: "Ancien affichage") == "Camille Anne De la Tour-Roux")
        #expect(SchoolOpeningWorkspace.prefilledDisplayName(accountCreationName: nil,
            knownPersonName: "  Camille Anne De la Tour-Roux\n") == "Camille Anne De la Tour-Roux")
        #expect(SchoolOpeningWorkspace.prefilledDisplayName(accountCreationName: "  ", knownPersonName: "Camille") == "Camille")
        #expect(SchoolOpeningWorkspace.prefilledDisplayName(accountCreationName: nil, knownPersonName: " \n") == nil)
        #expect(SchoolOpeningWorkspace.prefilledDisplayName(accountCreationName: nil, knownPersonName: "Nom public choisi",
            identityDisplayName: "Nom du fournisseur") == "Nom public choisi")
        #expect(SchoolOpeningWorkspace.prefilledDisplayName(accountCreationName: "Nom saisi", knownPersonName: nil,
            identityDisplayName: "Nom du fournisseur") == "Nom saisi")
    }

    @Test func anInterruptedOpeningReusesTheNameFromTheRestoredNativeSessionWithoutAPerson() async throws {
        let name = "Camille Anne De la Tour-Roux"
        let vault = MemoryVault()
        let state = try passwordState(configuration, idToken: accountIDToken(["name": name]))
        let session = IdentitySession(configuration: configuration, vault: vault, authorizer: UnusedAuthorizer(),
            passwordAuthorizer: PasswordStub(state: state))
        #expect(session.suggestedDisplayName == nil)
        #expect(await session.signIn(email: "camille@example.test", password: "synthetic-password"))
        #expect(session.suggestedDisplayName == name)

        let restored = IdentitySession(configuration: configuration, vault: vault, authorizer: UnusedAuthorizer())
        await restored.restore()
        #expect(restored.isAuthenticated)
        let proposed = SchoolOpeningWorkspace.prefilledDisplayName(accountCreationName: nil, knownPersonName: nil,
            identityDisplayName: restored.suggestedDisplayName)
        let model = opening(displayName: proposed)
        #expect(model.displayName == name)
        model.displayName = "Nom public choisi"
        model.prefillAccountDisplayName(restored.suggestedDisplayName)
        #expect(model.displayName == "Nom public choisi")
        await restored.signOut()
        #expect(restored.suggestedDisplayName == nil && vault.data == nil)
    }

    @Test func identityNameSuggestionKeepsWholeNamesAndNeedsTheSessionIssuerAndAudience() throws {
        let fullName = "Camille Anne De la Tour-Roux"
        let structured: [String: Any] = ["given_name": "Camille Anne", "family_name": "De la Tour-Roux"]
        #expect(IdentityDisplayName.suggestion(fromIDToken: try accountIDToken(structured), configuration: configuration) == fullName)
        var publicName = structured
        publicName["name"] = "Nom public distinct"
        #expect(IdentityDisplayName.suggestion(fromIDToken: try accountIDToken(publicName), configuration: configuration) == "Nom public distinct")
        let invalidClaims: [[String: Any]] = [
            ["name": fullName, "iss": "https://foreign.example.test"],
            ["name": fullName, "aud": "other-client"],
            ["name": fullName, "sub": ""],
            ["name": "Camille\nExemple"],
            ["name": String(repeating: "x", count: 201)],
            ["name": ["Camille"]],
            ["given_name": "Camille"]
        ]
        for values in invalidClaims {
            #expect(IdentityDisplayName.suggestion(fromIDToken: try accountIDToken(values), configuration: configuration) == nil)
        }
        let invalidTokens: [String?] = [nil, "invalid", "e30.invalid.signature", String(repeating: "x", count: 65_537)]
        for token in invalidTokens {
            #expect(IdentityDisplayName.suggestion(fromIDToken: token, configuration: configuration) == nil)
        }
    }

    @Test func aNameSuggestionIsNeverExposedWhenTheSessionCannotBeSaved() async throws {
        let vault = MemoryVault()
        vault.failWrites = true
        let state = try passwordState(configuration, idToken: accountIDToken(["name": "Camille Exemple"]))
        let session = IdentitySession(configuration: configuration, vault: vault, authorizer: UnusedAuthorizer(),
            passwordAuthorizer: PasswordStub(state: state))
        #expect(await session.signIn(email: "camille@example.test", password: "synthetic-password") == false)
        #expect(session.suggestedDisplayName == nil && !session.isAuthenticated)
    }

    /// #454 : « Ouvrir mon école » ne recrée rien. Un échec de l’ouverture reste sur le reçu avec son explication, et le
    /// même bouton réessaie la seule ouverture ; la création n’est envoyée qu’une fois.
    @Test func openingTheCreatedSchoolKeepsTheReceiptAndRetriesWithoutCreatingAnotherSchool() async throws {
        let transport = OpeningReceiptTransport()
        let model = SchoolOpeningWorkspace(client: SchoolOpeningClient(configuration: configuration, tokenSource: OpeningToken(), transport: transport),
            code: "K7Q4-MX2P", displayName: "Camille", email: "camille@example.test")
        model.schoolName = "Auto-école synthétique"
        await model.submit()
        let receipt = try #require(model.receipt)
        var attempts: [SchoolOpeningReceipt] = []
        let failed = await model.openSchool { attempts.append($0); return false }
        #expect(!failed)
        #expect(model.errorMessage == "Ton école n’a pas pu être ouverte. Réessaie.")
        #expect(model.receipt == receipt && !model.hasOpenedSchool && !model.isOpeningSchool)
        let opened = await model.openSchool { attempts.append($0); return true }
        #expect(opened)
        #expect(model.errorMessage == nil && model.hasOpenedSchool)
        // Une fois ouverte, un second appui n’ouvre plus rien.
        let again = await model.openSchool { attempts.append($0); return true }
        #expect(!again)
        #expect(attempts == [receipt, receipt])
        let requests = await transport.requests
        #expect(requests == 1)
    }

    @Test func schoolOpeningReusesAccountInformationAndDoesNotSelectInstructorByDefault() {
        let model = opening(displayName: "Camille Anne De la Tour-Roux")
        #expect(model.displayName == "Camille Anne De la Tour-Roux")
        #expect(model.contactEmail == "camille@example.test")
        #expect(!model.instructs)
        #expect(model.schoolName.isEmpty && !model.canSubmit)
        model.schoolName = "École synthétique"
        #expect(model.canSubmit)
        model.instructs = true
        #expect(model.instructs && model.canSubmit)
    }

    @Test func aLateAccountReadFillsOnlyTheUneditedOpeningName() {
        let untouched = opening(displayName: nil)
        untouched.prefillAccountDisplayName("Camille Anne De la Tour-Roux")
        #expect(untouched.displayName == "Camille Anne De la Tour-Roux")
        untouched.prefillAccountDisplayName("Autre affichage")
        #expect(untouched.displayName == "Camille Anne De la Tour-Roux")

        let edited = opening(displayName: nil)
        edited.displayName = "Nom choisi"
        edited.prefillAccountDisplayName("Nom du compte")
        #expect(edited.displayName == "Nom choisi")

        let cleared = opening(displayName: "Nom du compte")
        cleared.displayName = ""
        cleared.prefillAccountDisplayName("Nom du compte")
        #expect(cleared.displayName.isEmpty)
    }

    @Test(arguments: [SchoolAccessKind.learnerInvitation, .schoolOpening])
    func anExistingAccountKeepsTheInspectedCodeAndDestination(kind: SchoolAccessKind) async throws {
        let transport = AccessPreviewTransport(kind: kind)
        let model = try access(transport: transport)
        model.codeText = " k7q4 mx2p "
        await model.continueWithExistingAccount()
        #expect(model.step == .signIn)
        #expect(model.input == .code("K7Q4-MX2P"))
        #expect(model.preview?.kind == kind)
        #expect(await transport.codes == ["K7Q4-MX2P"])
        model.email = " camille@example.test "
        model.password = "synthetic-password"
        await model.signIn()
        #expect(model.isFinished)
        #expect(model.password.isEmpty)
        #expect(model.outcome == SchoolAccessOutcome(input: .code("K7Q4-MX2P"), kind: kind,
            displayName: nil, email: "camille@example.test"))
        #expect(await transport.codes == ["K7Q4-MX2P", "K7Q4-MX2P"])
    }

    @Test func editingAnInvitationClearsItsScopeButKeepsAccountFields() async throws {
        let model = try access(transport: AccessPreviewTransport(kind: .learnerInvitation))
        model.codeText = "K7Q4-MX2P"
        await model.inspect()
        model.firstName = "Camille"; model.email = "camille@example.test"; model.password = "synthetic-password"
        model.show(.code)
        #expect(model.input == nil && model.preview == nil && !model.canRegister)
        #expect(model.password.isEmpty && model.firstName == "Camille" && model.email == "camille@example.test")
        model.show(.register)
        #expect(model.step == .code)
    }

    @Test func recoveryKeepsTheInvitationAndEmailWithoutKeepingThePassword() async throws {
        let model = try access(transport: AccessPreviewTransport(kind: .learnerInvitation))
        model.codeText = "K7Q4-MX2P"
        await model.continueWithExistingAccount()
        model.email = "camille@example.test"; model.password = "synthetic-password"
        model.prepareRecovery()
        #expect(model.step == .signIn && model.input == .code("K7Q4-MX2P"))
        #expect(model.password.isEmpty && model.email == "camille@example.test")
        #expect(!model.isFinished && model.outcome == nil)
    }

    @Test func rejectedPastePreservesTheCodeAndNeverStartsAnInspection() async throws {
        let transport = AccessPreviewTransport(kind: .learnerInvitation)
        let model = try access(transport: transport)
        model.updateCode("K7Q4MX2P")
        for value in [String(repeating: "a", count: 2_049), String(repeating: "é", count: 1_025),
                      "K7Q4-MX2P extra", "https://foreign.example.test/app/ouvrir#token=K7Q4-MX2P", "not a code"] {
            model.pasteCode(value)
            #expect(model.codeText == "K7Q4-MX2P")
            #expect(model.codeInputError != nil)
            #expect(model.step == .code && model.input == nil && model.preview == nil)
        }
        #expect(await transport.codes.isEmpty)
        model.updateCode("K7Q4")
        #expect(model.codeInputError == nil && model.codeText == "K7Q4")
    }

    @Test func acceptedPasteHonorsTheExactByteLimitWithoutTruncating() async throws {
        let transport = AccessPreviewTransport(kind: .learnerInvitation)
        let model = try access(transport: transport)
        let code = "K7Q4-MX2P"
        model.pasteCode(code + String(repeating: " ", count: 2_048 - code.utf8.count))
        #expect(model.codeText == code && model.codeInputError == nil)
        let link = "https://drivy.example.test/app/ouvrir#token=K7Q4-MX2P"
        model.pasteCode(link)
        #expect(model.codeText == link && model.codeInputError == nil)
        #expect(model.parsedInput == .openingLink(code))
        model.pasteCode(link + String(repeating: " ", count: 2_049 - link.utf8.count))
        #expect(model.codeText == link && model.codeInputError != nil)
        #expect(await transport.codes.isEmpty)
    }

    @Test func systemPasteCannotTurnExcessCharactersIntoAnotherValidCode() throws {
        let model = try access(transport: AccessPreviewTransport(kind: .learnerInvitation))
        model.updateCode("K7Q4MX2P")
        model.updateCode("ABCD-EFGH-more-text")
        #expect(model.codeText == "K7Q4-MX2P" && model.codeInputError != nil)
        model.updateCode("ABCD-EFGH")
        #expect(model.codeText == "ABCD-EFGH" && model.codeInputError == nil)
    }

    @Test func anInvalidCodeKeepsTheExistingAccountOnTheCodeStep() async throws {
        let transport = AccessPreviewTransport(kind: nil)
        let model = try access(transport: transport)
        model.codeText = "K7Q4-MX2P"
        await model.continueWithExistingAccount()
        #expect(model.step == .code && model.input == nil && model.preview == nil)
        #expect(model.errorMessage == SchoolAccountFailure.invalidCode.localizedDescription)
        #expect(!model.isFinished && model.outcome == nil)
        #expect(await transport.codes == ["K7Q4-MX2P"])
    }

    @Test func anExistingAccountWithoutCodeSignsInWithoutInventingAJoinDestination() async throws {
        let transport = AccessPreviewTransport(kind: .learnerInvitation)
        let model = try access(transport: transport)
        model.show(.register)
        #expect(model.step == .code)
        model.codeText = " \n"
        await model.continueWithExistingAccount()
        #expect(model.step == .signIn)
        #expect(await transport.codes.isEmpty)
        model.email = "camille@example.test"
        model.password = "synthetic-password"
        await model.signIn()
        #expect(model.isFinished && model.outcome == nil)
    }

    private func access(transport: AccessPreviewTransport) throws -> SchoolAccessWorkspace {
        let identity = IdentitySession(configuration: configuration, vault: MemoryVault(), authorizer: UnusedAuthorizer(),
            passwordAuthorizer: PasswordStub(state: try passwordState(configuration)))
        return SchoolAccessWorkspace(client: SchoolAccountClient(configuration: configuration, transport: transport), identity: identity)
    }

    private func oauthError(_ code: String, status: Int, description: String? = "private-provider-detail") -> NSError {
        var body: [String: Any] = [OIDOAuthErrorFieldError: code]
        if let description { body[OIDOAuthErrorFieldErrorDescription] = description }
        return NSError(domain: OIDOAuthTokenErrorDomain, code: -10, userInfo: [
            OIDOAuthErrorResponseErrorKey: body,
            NSUnderlyingErrorKey: NSError(domain: OIDHTTPErrorDomain, code: status)
        ])
    }

    private func opening(displayName: String?) -> SchoolOpeningWorkspace {
        SchoolOpeningWorkspace(client: SchoolOpeningClient(configuration: configuration, tokenSource: OpeningToken()),
            code: "K7Q4-MX2P", displayName: displayName, email: "camille@example.test")
    }

    private func accountIDToken(_ values: [String: Any]) throws -> String {
        let defaults: [String: Any] = ["iss": configuration.issuer.absoluteString, "aud": configuration.clientID,
                                      "sub": "synthetic-unlinked-account"]
        let claims = defaults.merging(values) { _, supplied in supplied }
        func encode(_ value: [String: Any]) throws -> String {
            try JSONSerialization.data(withJSONObject: value).base64EncodedString()
                .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        }
        return try encode(["alg": "RS256"]) + "." + encode(claims) + ".synthetic-signature"
    }
}

private actor AccessPreviewTransport: SchoolHTTPTransport {
    let kind: SchoolAccessKind?
    private(set) var codes: [String] = []
    init(kind: SchoolAccessKind?) { self.kind = kind }
    func send(_ request: URLRequest) async throws -> SchoolHTTPResponse {
        let url = try #require(request.url)
        #expect(url.path == "/v1/access-codes/preview")
        let body = try JSONDecoder().decode([String: String].self, from: #require(request.httpBody))
        codes.append(try #require(body["code"]))
        let payload: [String: Any]
        if let kind {
            payload = ["data": ["kind": kind.rawValue, "schoolName": "École synthétique", "expiresAt": "2026-10-22T10:00:00Z"],
                       "serverTime": "2026-10-17T10:00:00Z"]
        } else { payload = ["code": "ACCESS_CODE_INVALID"] }
        return .init(data: try JSONSerialization.data(withJSONObject: payload), status: kind == nil ? 404 : 200,
            url: url, contentType: "application/json")
    }
}

private actor OpeningReceiptTransport: SchoolHTTPTransport {
    private(set) var requests = 0
    func send(_ request: URLRequest) async throws -> SchoolHTTPResponse {
        let url = try #require(request.url)
        #expect(url.path == "/v1/school-openings")
        requests += 1
        let payload: [String: Any] = ["data": ["schoolId": UUID().uuidString, "schoolName": "Auto-école synthétique", "status": "DRAFT",
                                               "membershipId": UUID().uuidString, "roles": ["ADMIN"]]]
        return .init(data: try JSONSerialization.data(withJSONObject: payload), status: 201, url: url, contentType: "application/json")
    }
}

@MainActor private final class OpeningToken: AccessTokenSource {
    func accessToken() async throws -> String { "synthetic-unrequested-opening-token" }
}

@MainActor
private func passwordState(_ configuration: AppConfiguration, idToken: String? = nil) throws -> OIDAuthState {
    let service = OIDServiceConfiguration(authorizationEndpoint: URL(string: "https://drivy.example.test/identity/realms/drivy/auth")!,
        tokenEndpoint: URL(string: "https://drivy.example.test/identity/realms/drivy/token")!, issuer: configuration.issuer)
    let request = OIDCPolicy.request(service: service, configuration: configuration)
    let response = OIDAuthorizationResponse(request: request,
        parameters: ["code": "password-sign-in" as NSString, "state": (request.state ?? "") as NSString])
    let exchange = try #require(response.tokenExchangeRequest())
    var parameters: [String: NSObject & NSCopying] = [
        "access_token": "synthetic-test-access" as NSString, "refresh_token": "synthetic-test-refresh" as NSString,
        "token_type": "Bearer" as NSString, "expires_in": NSNumber(value: 300)
    ]
    if let idToken { parameters["id_token"] = idToken as NSString }
    let token = OIDTokenResponse(request: exchange, parameters: parameters)
    return OIDAuthState(authorizationResponse: response, tokenResponse: token)
}

@MainActor private final class MemoryVault: IdentityVault {
    var data: Data?
    var failWrites = false
    func read() throws -> Data? { data }
    func write(_ value: Data) throws {
        if failWrites { throw IdentityFailure.storage }
        data = value
    }
    func clear() throws { data = nil }
}

@MainActor private final class PasswordStub: PasswordAuthorizing {
    let state: OIDAuthState?
    let failure: Error?
    var lastEmail: String?
    init(state: OIDAuthState?, failure: Error? = nil) { self.state = state; self.failure = failure }
    func signIn(email: String, password: String, configuration: AppConfiguration) async throws -> OIDAuthState {
        lastEmail = email
        if let failure { throw failure }
        guard let state else { throw IdentityFailure.unavailable }
        return state
    }
}

/// La page du fournisseur, simulée : elle note l’e-mail qui la préremplit et rend le résultat prévu.
@MainActor private final class HostedStub: IdentityAuthorizing {
    let result: Result<OIDAuthState, Error>
    private(set) var hints: [String?] = []
    init(result: Result<OIDAuthState, Error>) { self.result = result }
    func authorize(configuration: AppConfiguration, presenting: UIViewController) async throws -> OIDAuthState {
        try await authorize(configuration: configuration, presenting: presenting, loginHint: nil)
    }
    func authorize(configuration: AppConfiguration, presenting: UIViewController, loginHint: String?) async throws -> OIDAuthState {
        hints.append(loginHint)
        return try result.get()
    }
    func freshToken(for state: OIDAuthState) async throws -> String { "synthetic-test-access" }
    func cancel() {}
    func handleRedirect(_ url: URL) -> Bool { false }
}

@MainActor private final class UnusedAuthorizer: IdentityAuthorizing {
    func authorize(configuration: AppConfiguration, presenting: UIViewController) async throws -> OIDAuthState { throw IdentityFailure.unavailable }
    func freshToken(for state: OIDAuthState) async throws -> String { "synthetic-test-access" }
    func cancel() {}
    func handleRedirect(_ url: URL) -> Bool { false }
}
