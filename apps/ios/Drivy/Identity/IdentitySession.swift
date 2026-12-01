import Foundation
import Observation
import UIKit
@preconcurrency import AppAuth

@MainActor
@Observable
final class IdentitySession: AccessTokenSource {
    private(set) var isAuthenticated = false
    private(set) var isWorking = false
    private(set) var errorMessage: String?
    /// La vue ne déduit jamais la nature d’un refus depuis un texte traduit.
    private(set) var signInFailure: IdentityFailure?
    private var sessionDisplayName: String?
    var suggestedDisplayName: String? { isAuthenticated ? sessionDisplayName : nil }

    @ObservationIgnored private let configuration: AppConfiguration?
    @ObservationIgnored private let vault: any IdentityVault
    @ObservationIgnored private let authorizer: any IdentityAuthorizing
    @ObservationIgnored private let passwordAuthorizer: any PasswordAuthorizing
    @ObservationIgnored private var state: OIDAuthState?
    @ObservationIgnored private var generation = UUID()
    @ObservationIgnored private var restored = false
    @ObservationIgnored private var refreshTask: Task<String, Error>?
    @ObservationIgnored private var refreshID: UUID?
    /// Fin de session push (#120), posée par l'app avant `restore()` : l'identité ne connaît ni l'interface ni le service
    /// de notification, elle annonce seulement qu'une session s'est terminée (restauration échouée, renouvellement refusé,
    /// Trousseau en échec). La déconnexion explicite l'appelle avant `signOut()`, depuis son geste. Une fin de session
    /// survenue avant la pose est retenue et annoncée à la pose : une restauration qui échoue au lancement ne se perd pas.
    @ObservationIgnored var sessionEnded: (@MainActor () async -> Void)? {
        didSet {
            guard sessionEndUnannounced, let sessionEnded else { return }
            sessionEndUnannounced = false
            Task { await sessionEnded() }
        }
    }
    @ObservationIgnored private var sessionEndUnannounced = false

    convenience init(configuration: AppConfiguration?) {
        self.init(configuration: configuration, vault: KeychainIdentityVault(), authorizer: AppAuthAuthorization())
    }

    init(configuration: AppConfiguration?, vault: any IdentityVault, authorizer: any IdentityAuthorizing,
         passwordAuthorizer: (any PasswordAuthorizing)? = nil) {
        self.configuration = configuration.flatMap { $0.isValid ? $0 : nil }
        self.vault = vault
        self.authorizer = authorizer
        self.passwordAuthorizer = passwordAuthorizer ?? AppAuthPasswordAuthorization()
    }

    func restore() async {
        guard !restored, !isWorking else { return }
        restored = true
        guard let configuration else { errorMessage = IdentityFailure.notConfigured.localizedDescription; return }
        let expected = generation
        isWorking = true
        defer { if generation == expected { isWorking = false } }
        do {
            guard let data = try vault.read() else { return }
            let restoredState = try StoredIdentity.decode(data, configuration: configuration)
            guard restoredState.isAuthorized else { throw IdentityFailure.reauthentication }
            state = restoredState
            sessionDisplayName = IdentityDisplayName.suggestion(fromIDToken: restoredState.lastTokenResponse?.idToken,
                                                               configuration: configuration)
            _ = try await accessToken()
        } catch {
            guard generation == expected else { return }
            // Fournisseur d’identité injoignable (hors réseau, panne) : la session enregistrée reste autorisée,
            // ce n’est pas une session expirée. L’app s’ouvre ; chaque lecture retentera le rafraîchissement
            // et dira « connexion impossible » avec « Réessayer », au lieu d’imposer une reconnexion complète.
            if error as? IdentityFailure == .unavailable, state?.isAuthorized == true {
                isAuthenticated = true
                errorMessage = nil
                return
            }
            isAuthenticated = false
            if !(error is CancellationError) {
                errorMessage = message(for: error)
                // Restauration échouée : la session push se termine avec elle, l'appareil inscrit est révoqué (#120).
                await announceSessionEnd()
            }
        }
    }

    /// Annonce une fin de session à qui de droit. Sans accroche posée, l'annonce est retenue : la restauration du
    /// lancement peut échouer avant que l'app ait posé `sessionEnded`, et l'appareil doit tout de même être révoqué.
    private func announceSessionEnd() async {
        guard let sessionEnded else {
            sessionEndUnannounced = true
            return
        }
        await sessionEnded()
    }

    func signIn(presenting: UIViewController) async {
        await hostedSignIn(presenting: presenting, loginHint: nil, setupOnCancel: false)
    }

    /// Compte à finaliser (#505) : le password grant a reconnu le mot de passe, mais Keycloak exige d’abord une étape
    /// (mot de passe temporaire à remplacer, profil, e-mail). Sa page de connexion la fait faire, puis revient connectée
    /// par le même chemin que la connexion par navigateur. Seul l’e-mail préremplit la page ; le mot de passe saisi
    /// dans l’app n’y va pas. Page fermée sans aller au bout : l’étape reste à finir, « Continuer » reste proposé.
    /// Rend `true` une fois connecté.
    @discardableResult
    func continueAccountSetup(presenting: UIViewController, email: String) async -> Bool {
        await hostedSignIn(presenting: presenting, loginHint: email.trimmingCharacters(in: .whitespacesAndNewlines),
                           setupOnCancel: true)
    }

    @discardableResult
    private func hostedSignIn(presenting: UIViewController, loginHint: String?, setupOnCancel: Bool) async -> Bool {
        guard !isWorking, !isAuthenticated else { return isAuthenticated }
        guard let configuration else { errorMessage = IdentityFailure.notConfigured.localizedDescription; return false }
        generation = UUID()
        authorizer.cancel()
        refreshTask?.cancel()
        refreshTask = nil
        refreshID = nil
        state = nil
        sessionDisplayName = nil
        let expected = generation
        isWorking = true
        clearError()
        defer { if generation == expected { isWorking = false } }
        do {
            try Task.checkCancellation()
            let newState = try await withTaskCancellationHandler {
                try await authorizer.authorize(configuration: configuration, presenting: presenting, loginHint: loginHint)
            } onCancel: {
                Task { @MainActor [weak self] in
                    guard let self, self.generation == expected else { return }
                    self.authorizer.cancel()
                }
            }
            try Task.checkCancellation()
            guard generation == expected else { throw CancellationError() }
            guard newState.isAuthorized, OIDCPolicy.accepts(newState, configuration: configuration),
                  newState.lastTokenResponse?.accessToken?.isEmpty == false,
                  newState.lastTokenResponse?.tokenType?.lowercased() == "bearer" else { throw IdentityFailure.reauthentication }
            // La session n'est annoncée connectée qu'après écriture durable dans le Trousseau.
            try vault.write(StoredIdentity.encode(newState, configuration: configuration))
            state = newState
            sessionDisplayName = IdentityDisplayName.suggestion(fromIDToken: newState.lastTokenResponse?.idToken,
                                                               configuration: configuration)
            restored = true
            isAuthenticated = true
            return true
        } catch {
            guard generation == expected else { return false }
            if !(error is CancellationError) {
                signInFailure = error as? IdentityFailure ?? .unavailable
                errorMessage = message(for: error)
            } else if setupOnCancel {
                signInFailure = .accountSetupRequired
                errorMessage = IdentityFailure.accountSetupRequired.localizedDescription
            }
            return false
        }
    }

    /// Connexion par le formulaire de l’app. Même règle que par le navigateur : la session n’est annoncée
    /// connectée qu’après son écriture durable dans le Trousseau. Rend `true` une fois connecté.
    @discardableResult
    func signIn(email: String, password: String) async -> Bool {
        guard !isWorking, !isAuthenticated else { return isAuthenticated }
        clearError()
        guard let configuration else {
            signInFailure = .notConfigured; errorMessage = IdentityFailure.notConfigured.localizedDescription; return false
        }
        generation = UUID()
        authorizer.cancel()
        refreshTask?.cancel()
        refreshTask = nil
        refreshID = nil
        state = nil
        sessionDisplayName = nil
        let expected = generation
        isWorking = true
        errorMessage = nil
        defer { if generation == expected { isWorking = false } }
        do {
            let newState = try await passwordAuthorizer.signIn(email: email.trimmingCharacters(in: .whitespacesAndNewlines),
                                                               password: password, configuration: configuration)
            try Task.checkCancellation()
            guard generation == expected else { throw CancellationError() }
            guard newState.isAuthorized, OIDCPolicy.accepts(newState, configuration: configuration),
                  newState.lastTokenResponse?.accessToken?.isEmpty == false,
                  newState.lastTokenResponse?.tokenType?.lowercased() == "bearer" else { throw IdentityFailure.reauthentication }
            try vault.write(StoredIdentity.encode(newState, configuration: configuration))
            state = newState
            sessionDisplayName = IdentityDisplayName.suggestion(fromIDToken: newState.lastTokenResponse?.idToken,
                                                               configuration: configuration)
            restored = true
            isAuthenticated = true
            return true
        } catch {
            guard generation == expected else { return false }
            if !(error is CancellationError) {
                signInFailure = error as? IdentityFailure ?? .unavailable
                errorMessage = message(for: error)
            }
            return false
        }
    }

    /// Efface le message affiché (nouvelle saisie, autre écran).
    func clearError() { errorMessage = nil; signInFailure = nil }

    func accessToken() async throws -> String {
        try Task.checkCancellation()
        guard let configuration else { throw IdentityFailure.notConfigured }
        guard let state, state.isAuthorized else { throw IdentityFailure.reauthentication }
        let expected = generation
        if let refreshTask {
            let token = try await refreshTask.value
            try Task.checkCancellation()
            guard generation == expected else { throw CancellationError() }
            return token
        }
        let id = UUID()
        refreshID = id
        let task = Task { @MainActor [self] in
            defer {
                if refreshID == id { refreshTask = nil; refreshID = nil }
            }
            do {
                let token = try await authorizer.freshToken(for: state)
                try Task.checkCancellation()
                guard generation == expected else { throw CancellationError() }
                try vault.write(StoredIdentity.encode(state, configuration: configuration))
                if let idToken = state.lastTokenResponse?.idToken {
                    sessionDisplayName = IdentityDisplayName.suggestion(fromIDToken: idToken, configuration: configuration)
                }
                isAuthenticated = true
                errorMessage = nil
                return token
            } catch {
                guard generation == expected else { throw CancellationError() }
                var ended = false
                if !state.isAuthorized {
                    ended = isAuthenticated
                    self.state = nil
                    sessionDisplayName = nil
                    isAuthenticated = false
                    do { try vault.clear() } catch { errorMessage = IdentityFailure.storage.localizedDescription }
                }
                if let failure = error as? IdentityFailure, case .storage = failure {
                    ended = ended || isAuthenticated
                    self.state = nil
                    sessionDisplayName = nil
                    isAuthenticated = false
                }
                if !(error is CancellationError) { errorMessage = message(for: error) }
                // Renouvellement refusé ou Trousseau en échec : la session push se termine avec la session (#120),
                // une seule fois par fin de session.
                if ended, !(error is CancellationError) { await announceSessionEnd() }
                if error is CancellationError { throw CancellationError() }
                throw error as? IdentityFailure ?? IdentityFailure.unavailable
            }
        }
        refreshTask = task
        let token = try await task.value
        try Task.checkCancellation()
        guard generation == expected else { throw CancellationError() }
        return token
    }

    /// Un 401 reçu avec le jeton courant (horloge de l’appareil en retard, session révoquée chez le fournisseur) :
    /// AppAuth le renouvelle au prochain `accessToken()`. Un jeton déjà remplacé ou un renouvellement en cours
    /// ne force rien ; seul l’échec de ce renouvellement conclut à une session expirée.
    func invalidateAccessToken(_ token: String) async -> Bool {
        guard let state, state.isAuthorized else { return false }
        if refreshTask != nil { return true }
        guard let current = state.lastTokenResponse?.accessToken, current == token else { return true }
        state.setNeedsTokenRefresh()
        return true
    }

    /// A fresh provider login is checked against the current server Person before
    /// replacing the durable session. The API still validates signed auth_time.
    func reauthenticate(presenting: UIViewController, expectedPersonID: UUID) async -> Bool {
        guard !isWorking, isAuthenticated, let configuration else { return false }
        generation = UUID(); let expected = generation
        authorizer.cancel(); refreshTask?.cancel(); refreshTask = nil; refreshID = nil
        isWorking = true; errorMessage = nil
        defer { if generation == expected { isWorking = false } }
        do {
            let candidate = try await withTaskCancellationHandler {
                try await authorizer.reauthorize(configuration: configuration, presenting: presenting)
            } onCancel: {
                Task { @MainActor [weak self] in
                    guard let self, self.generation == expected else { return }
                    self.authorizer.cancel()
                }
            }
            try Task.checkCancellation()
            guard generation == expected else { return false }
            guard candidate.isAuthorized, OIDCPolicy.accepts(candidate, configuration: configuration),
                  candidate.lastTokenResponse?.tokenType?.lowercased() == "bearer",
                  let token = candidate.lastTokenResponse?.accessToken, !token.isEmpty else { throw IdentityFailure.reauthentication }
            let source = ReauthenticationTokenSource(token: token)
            let person: SchoolPerson
            do { person = try await DrivyAPIClient(baseURL: configuration.apiBaseURL, tokenSource: source).me() }
            catch SchoolAPIError.identityNotLinked { throw IdentityFailure.differentAccount }
            guard generation == expected, !Task.isCancelled else { return false }
            guard person.personId == expectedPersonID else { throw IdentityFailure.differentAccount }
            try vault.write(StoredIdentity.encode(candidate, configuration: configuration))
            state = candidate
            sessionDisplayName = IdentityDisplayName.suggestion(fromIDToken: candidate.lastTokenResponse?.idToken,
                                                               configuration: configuration)
            restored = true
            isAuthenticated = true
            return true
        } catch {
            guard generation == expected else { return false }
            if !(error is CancellationError) { errorMessage = message(for: error) }
            return false
        }
    }

    func signOut() async {
        // Changer la génération avant d'annuler : aucun callback tardif ne réécrit les jetons.
        generation = UUID()
        authorizer.cancel()
        refreshTask?.cancel()
        refreshTask = nil
        refreshID = nil
        state = nil
        sessionDisplayName = nil
        restored = true
        isAuthenticated = false
        isWorking = false
        errorMessage = nil
        signInFailure = nil
        do { try vault.clear() }
        catch { errorMessage = "La session est fermée dans l’app, mais son effacement du Trousseau a échoué. Déverrouille l’appareil puis réessaie de te déconnecter." }
    }

    @discardableResult
    func handleRedirect(_ url: URL) -> Bool {
        guard url.scheme == AppConfiguration.callback.scheme, url.host == nil,
              url.path == AppConfiguration.callback.path, url.fragment == nil else { return false }
        return authorizer.handleRedirect(url)
    }

    private func message(for error: Error) -> String {
        // Les messages du fournisseur peuvent contenir des réponses sensibles : ne pas les exposer.
        (error as? IdentityFailure ?? .unavailable).localizedDescription
    }
}

@MainActor private final class ReauthenticationTokenSource: AccessTokenSource {
    let token: String
    init(token: String) { self.token = token }
    func accessToken() async throws -> String { token }
}
