import UIKit
import XCTest

/// Real SchoolRootView, IdentitySession.restore, scenePhase and AppCoverPresenter; only I/O is synthetic.
@MainActor final class SchoolRootEntryTests: XCTestCase {
    func testDraftBlocksPersonalWelcomeUntilForegroundConfirmsActiveStaff() {
        let app = launch("draft-to-staff")
        defer { app.terminate() }
        assertDraft(app)
        capture(name: "root-entry-draft-before-staff-activation")

        returnFromBackground(app)
        // Same person, membership, roles and epoch: school activation alone must offer the real STAFF welcome.
        let start = app.buttons["onboarding-start"]
        XCTAssertTrue(start.waitForExistence(timeout: 25), app.debugDescription)
        XCTAssertTrue(start.isHittable)
        XCTAssertTrue(app.buttons["onboarding-later"].isHittable)
        XCTAssertFalse(app.buttons["school-open-portal"].exists)
        capture(name: "root-entry-foreground-staff-welcome")
    }

    func testForegroundRereadsRightsAndKeepsAdminOnlyInTheWebEntry() {
        let app = launch("draft-to-administration")
        defer { app.terminate() }
        assertDraft(app)
        capture(name: "root-entry-draft-before-role-change")

        returnFromBackground(app)
        let portal = app.buttons["school-open-portal"]
        let updated = NSPredicate(format: "exists == true AND label == %@", "Ouvrir le portail web")
        expectation(for: updated, evaluatedWith: portal)
        waitForExpectations(timeout: 25)
        XCTAssertTrue(portal.isHittable)
        XCTAssertTrue(app.staticTexts["Gestion de votre école"].exists)
        XCTAssertFalse(app.buttons["onboarding-start"].waitForExistence(timeout: 2))
        assertNoFieldActions(app)
        capture(name: "root-entry-foreground-administration-only")
    }

    /// #454 : un responsable déjà inscrit ailleurs ouvre son école avec un code ; la réponse se perd, « Réessayer » renvoie
    /// la même opération (la fixture refuse toute autre) et l’app ouvre l’école créée, en préparation, à la place de l’ancienne.
    func testExistingAccountOpensItsSchoolWithACodeAfterALostResponse() {
        let app = launch("opening-existing-account", run: UUID().uuidString)
        defer { app.terminate() }
        signInWithOpeningCode(app)
        submitOpeningUntilTheResponseIsLost(app)

        app.buttons["opening-submit"].tap()
        let open = app.buttons["opening-open-school"]
        XCTAssertTrue(open.waitForExistence(timeout: 25), app.debugDescription)
        capture(name: "root-entry-opening-receipt")
        open.tap()
        assertPreparation(app)
        capture(name: "root-entry-opening-created-school")
    }

    /// #454 : la réponse perdue puis l’app relancée, l’école créée est déjà sur le compte ; elle s’ouvre en préparation
    /// sans seconde ouverture (la fixture arrête le test si une autre opération arrive).
    func testLostOpeningResponseSurvivesARestartWithoutASecondSchool() {
        let run = UUID().uuidString
        let first = launch("opening-existing-account", run: run)
        signInWithOpeningCode(first)
        submitOpeningUntilTheResponseIsLost(first)
        first.terminate()

        let app = launch("opening-existing-account", run: run)
        defer { app.terminate() }
        let choices = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "school-choice-"))
        let created = choices.matching(NSPredicate(format: "label CONTAINS %@", Self.createdSchoolName)).firstMatch
        XCTAssertTrue(created.waitForExistence(timeout: 25), app.debugDescription)
        XCTAssertEqual(choices.count, 2)
        XCTAssertFalse(app.otherElements["school-opening"].exists)
        capture(name: "root-entry-opening-after-restart")
        created.tap()
        assertPreparation(app)
    }

    /// #454 : un code tapé au clavier se met en forme XXXX-XXXX au fil de la frappe et permet de continuer. Chaque
    /// caractère attend son affichage ; la valeur réellement affichée après chaque frappe accompagne l’échec éventuel.
    func testTypedOpeningCodeIsFormattedWhileTyping() {
        let app = launch("opening-new-account", run: UUID().uuidString)
        defer { app.terminate() }
        let code = openCodeEntry(app)
        code.tap()
        var typed = ""
        var shownAfterEachKey: [String] = []
        for character in Self.displayedOpeningCode where character != "-" {
            code.typeText(String(character))
            typed.append(character)
            let expected = SchoolRootEntryTests.formatted(typed)
            _ = XCTWaiter.wait(for: [XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "value == %@", expected), object: code)], timeout: 5)
            shownAfterEachKey.append(code.value as? String ?? "?")
        }
        XCTAssertEqual(code.value as? String, Self.displayedOpeningCode,
                       "Affiché après chaque frappe : \(shownAfterEachKey.joined(separator: " | "))")
        let next = app.buttons["access-code-continue"]
        XCTAssertTrue(next.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(next.isEnabled, "Affiché après chaque frappe : \(shownAfterEachKey.joined(separator: " | "))")
        capture(name: "root-entry-opening-code-typed")
    }

    /// La mise en forme attendue du champ (`SchoolInvitationCode.formatted`), recopiée ici : la cible de test UI
    /// ne compile pas le code de l’app.
    private static func formatted(_ typed: String) -> String {
        typed.count > 4 ? String(typed.prefix(4)) + "-" + String(typed.dropFirst(4)) : typed
    }

    /// #454 : le même parcours avec un compte créé par le code (aucune école auparavant) : la fixture refuse
    /// toute création de compte au scénario du compte existant, et toute connexion autre que celle du compte créé.
    func testNewAccountOpensItsSchoolWithACodeInPreparation() {
        let app = launch("opening-new-account", run: UUID().uuidString)
        defer { app.terminate() }
        enterOpeningCode(app)
        app.buttons["access-code-continue"].tap()
        let firstName = app.textFields["access-first-name"]
        XCTAssertTrue(firstName.waitForExistence(timeout: 10), app.debugDescription)
        firstName.tap()
        firstName.typeText("Responsable")
        let lastName = app.textFields["access-last-name"]
        lastName.tap()
        lastName.typeText("exemple")
        let email = app.textFields["access-email"]
        email.tap()
        email.typeText("responsable@example.invalid")
        let secret = app.secureTextFields["access-password"]
        secret.tap()
        // Sur iPad, AutoFill peut ouvrir son panneau après le premier caractère et intercepter le reste.
        // Utiliser la proposition système si elle apparaît, avant ou pendant la saisie du mot de passe de test.
        let register = app.buttons["access-register"]
        let strongPassword = app.buttons["GenerateStrongPasswordButton"]
        if !strongPassword.exists {
            secret.typeText(UUID().uuidString)
        }
        if strongPassword.exists || (!register.isEnabled && strongPassword.waitForExistence(timeout: 10)) {
            strongPassword.tap()
        }
        let enabled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: register)
        XCTAssertEqual(XCTWaiter.wait(for: [enabled], timeout: 10), .completed,
                       "Le formulaire de création de compte doit pouvoir être envoyé après la saisie du mot de passe.")
        register.tap()
        submitOpeningUntilTheResponseIsLost(app)

        app.buttons["opening-submit"].tap()
        let open = app.buttons["opening-open-school"]
        XCTAssertTrue(open.waitForExistence(timeout: 25), app.debugDescription)
        open.tap()
        assertPreparation(app)
        capture(name: "root-entry-opening-new-account")
    }

    /// #505 : un mauvais mot de passe reste « incorrect » ; le mot de passe temporaire, reconnu mais à remplacer, montre
    /// l’étape à finir et « Continuer », qui ouvre la page de l’école (synthétique, préremplie avec l’e-mail) et revient
    /// connecté. La valeur temporaire est celle du run, aléatoire ; aucun secret n’est écrit dans le dépôt.
    func testAccountWithAPendingStepIsNotRefusedAsIncorrectAndContinuesToTheSchool() {
        let provisional = UUID().uuidString
        let app = launch("account-setup", run: provisional)
        defer { app.terminate() }
        let email = app.textFields["school-sign-in-email"]
        XCTAssertTrue(email.waitForExistence(timeout: 25), app.debugDescription)
        email.tap(); email.typeText("responsable@example.invalid\n")
        let field = app.secureTextFields["school-sign-in-password"]
        field.typeText(UUID().uuidString + "\n")

        let error = app.descendants(matching: .any)["school-sign-in-error"]
        XCTAssertTrue(error.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(text(containing: "E-mail ou mot de passe incorrect.", in: app).exists, app.debugDescription)
        XCTAssertFalse(app.buttons["school-sign-in-continue"].exists)

        field.tap()
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 40))
        field.typeText(provisional + "\n")
        let setup = app.descendants(matching: .any)["school-sign-in-setup"]
        XCTAssertTrue(setup.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(text(containing: "Finalise ton compte", in: app).exists, app.debugDescription)
        XCTAssertFalse(error.exists)
        XCTAssertFalse(text(containing: "incorrect", in: app).exists)
        let next = app.buttons["school-sign-in-continue"]
        XCTAssertTrue(next.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(next.isHittable)
        XCTAssertFalse(app.buttons["school-sign-in"].exists)
        capture(name: "root-entry-account-setup")

        next.tap()
        assertDraft(app)
        capture(name: "root-entry-account-setup-signed-in")
    }

    /// Le texte d’un message, quel que soit l’élément qui le porte (le conteneur identifié ou son texte combiné).
    private func text(containing value: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", value)).firstMatch
    }

    private static let createdSchoolName = "Auto-école du test"
    /// Le code d’ouverture que la fixture reconnaît (`SchoolRootEntryFixture.code`), tel que le champ l’affiche.
    private static let displayedOpeningCode = "K7PQ-M2XR"

    /// Accueil déconnecté → « J’ai un code » : le champ du code, vide.
    private func openCodeEntry(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let withCode = app.buttons["school-sign-in-with-code"]
        XCTAssertTrue(withCode.waitForExistence(timeout: 25), app.debugDescription, file: file, line: line)
        withCode.tap()
        let code = app.textFields["access-code-field"]
        XCTAssertTrue(code.waitForExistence(timeout: 10), app.debugDescription, file: file, line: line)
        return code
    }

    /// Accueil déconnecté → « J’ai un code » → code d’ouverture collé par le bouton « Coller » de l’app.
    private func enterOpeningCode(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        // Le presse-papiers est rempli avant l’écran du code : le bouton système s’active dès qu’il y trouve du texte.
        UIPasteboard.general.string = Self.displayedOpeningCode
        let code = openCodeEntry(app, file: file, line: line)
        // Par son identifiant seulement : sur iPad, la barre du clavier porte aussi un bouton système « Coller ».
        let paste = app.buttons["access-code-paste"]
        XCTAssertTrue(paste.waitForExistence(timeout: 10), app.debugDescription, file: file, line: line)
        paste.tap()
        // Une lecture d’accessibilité peut dépasser le délai alors que le collage a abouti.
        // Le champ relu et la poursuite du formulaire prouvent le collage.
        _ = XCTWaiter.wait(for: [XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value == %@", Self.displayedOpeningCode), object: code)], timeout: 10)
        XCTAssertEqual(code.value as? String, Self.displayedOpeningCode, "Le champ doit afficher le code collé.", file: file, line: line)
    }

    /// Code d’ouverture → « J’ai déjà un compte » → connexion par le formulaire de l’app.
    private func signInWithOpeningCode(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        enterOpeningCode(app, file: file, line: line)
        app.buttons["access-code-sign-in"].tap()
        let email = app.textFields["access-sign-in-email"]
        XCTAssertTrue(email.waitForExistence(timeout: 10), app.debugDescription, file: file, line: line)
        email.tap()
        email.typeText("responsable@example.invalid")
        let secret = app.secureTextFields["access-sign-in-password"]
        secret.tap()
        // Aucun secret écrit dans le dépôt : le fournisseur de la fixture accepte toute valeur non vide.
        secret.typeText(UUID().uuidString)
        app.buttons["access-sign-in"].tap()
    }

    /// Formulaire d’ouverture prérempli par le compte ; la première réponse se perd, la demande reste à renvoyer.
    private func submitOpeningUntilTheResponseIsLost(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let schoolName = app.textFields["opening-school-name"]
        XCTAssertTrue(schoolName.waitForExistence(timeout: 25), app.debugDescription, file: file, line: line)
        let prefilled = NSPredicate(format: "value == %@", "Responsable exemple")
        expectation(for: prefilled, evaluatedWith: app.textFields["opening-display-name"])
        waitForExpectations(timeout: 15)
        XCTAssertEqual(app.textFields["opening-contact-email"].value as? String, "responsable@example.invalid", file: file, line: line)
        schoolName.tap()
        schoolName.typeText(Self.createdSchoolName)
        let submit = app.buttons["opening-submit"]
        submit.tap()
        let retry = NSPredicate(format: "label == %@ AND enabled == true", "Réessayer")
        expectation(for: retry, evaluatedWith: submit)
        waitForExpectations(timeout: 25)
        capture(name: "root-entry-opening-response-lost")
    }

    /// L’école créée par le code, brouillon et administrateur seul : sa préparation continue sur le web.
    private func assertPreparation(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let portal = app.buttons["school-open-portal"]
        let preparation = NSPredicate(format: "exists == true AND label == %@", "Continuer la préparation sur le web")
        expectation(for: preparation, evaluatedWith: portal)
        waitForExpectations(timeout: 25)
        XCTAssertTrue(portal.isHittable, file: file, line: line)
        XCTAssertFalse(app.buttons["onboarding-start"].exists, file: file, line: line)
        assertNoFieldActions(app, file: file, line: line)
    }

    private func assertDraft(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let portal = app.buttons["school-open-portal"]
        XCTAssertTrue(portal.waitForExistence(timeout: 25), app.debugDescription, file: file, line: line)
        XCTAssertEqual(portal.label, "Continuer la préparation sur le web", file: file, line: line)
        XCTAssertTrue(portal.isHittable, file: file, line: line)
        XCTAssertFalse(app.buttons["onboarding-start"].waitForExistence(timeout: 2), file: file, line: line)
        assertNoFieldActions(app, file: file, line: line)
    }

    private func assertNoFieldActions(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        for title in ["Aujourd’hui", "Agenda", "Élèves"] {
            XCTAssertFalse(app.buttons.matching(identifier: title).firstMatch.exists, file: file, line: line)
        }
    }

    private func returnFromBackground(_ app: XCUIApplication) {
        // No refresh button and no test-only lifecycle callback: exercise the real OS scene transition.
        XCUIDevice.shared.press(.home)
        let background = NSPredicate(format: "state == %d OR state == %d",
            XCUIApplication.State.runningBackground.rawValue, XCUIApplication.State.runningBackgroundSuspended.rawValue)
        expectation(for: background, evaluatedWith: app)
        waitForExpectations(timeout: 10)
        app.activate()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10))
    }

    private func launch(_ scenario: String, run: String? = nil) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["DRIVY_ROOT_ENTRY_SCENARIO"] = scenario
        if let run { app.launchEnvironment["DRIVY_ROOT_ENTRY_RUN"] = run }
        app.launchArguments = ["-AppleLanguages", "(fr)", "-AppleLocale", "fr_CH"]
        app.launch()
        return app
    }

    private func capture(name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
