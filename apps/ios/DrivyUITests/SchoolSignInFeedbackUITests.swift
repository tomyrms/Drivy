import XCTest

@MainActor final class SchoolSignInFeedbackUITests: XCTestCase {
    func testNetworkFailureStaysAtFormLevelWhenTheEmailChanges() {
        let app = launch("sign-in-network-error")
        let notice = app.descendants(matching: .any)["school-sign-in-error"]
        XCTAssertTrue(notice.waitForExistence(timeout: 15))
        let email = app.textFields["school-sign-in-email"]
        email.tap(); email.typeText("camille@example.test")
        XCTAssertTrue(notice.exists)
        XCTAssertTrue(app.staticTexts["La connexion n’a pas abouti. Vérifie le réseau puis réessaie."].exists)
        XCTAssertEqual(app.secureTextFields["school-sign-in-password"].label, "Mot de passe")
    }

    func testCredentialFailureCanBeClearedByCorrectingTheEmail() {
        let app = launch("sign-in-error")
        let notice = app.descendants(matching: .any)["school-sign-in-error"]
        XCTAssertTrue(notice.waitForExistence(timeout: 15))
        let email = app.textFields["school-sign-in-email"]
        email.tap(); email.typeText("camille@example.test")
        XCTAssertFalse(notice.exists)
        XCTAssertFalse(app.staticTexts["E-mail ou mot de passe incorrect."].exists)
    }

    func testRateLimitDoesNotDisappearWhenThePasswordChanges() {
        let app = launch("sign-in-attempts")
        let notice = app.descendants(matching: .any)["school-sign-in-error"]
        XCTAssertTrue(notice.waitForExistence(timeout: 15))
        let password = app.secureTextFields["school-sign-in-password"]
        password.tap(); password.typeText("synthetic-password")
        XCTAssertTrue(notice.exists)
        XCTAssertTrue(app.staticTexts["Trop d’essais de connexion. Patiente quelques minutes avant de réessayer."].exists)
        XCTAssertFalse(app.staticTexts["E-mail ou mot de passe incorrect."].exists)
    }

    /// #505 : un compte à finaliser n’est pas une erreur : pas de triangle ni d’« incorrect », mais l’étape et « Continuer ».
    /// Une autre saisie redemande la connexion.
    func testAccountSetupIsAStepToFinishNotAnError() {
        let app = launch("sign-in-setup")
        let setup = app.descendants(matching: .any)["school-sign-in-setup"]
        XCTAssertTrue(setup.waitForExistence(timeout: 15))
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Finalise ton compte")).firstMatch.exists,
                      app.debugDescription)
        XCTAssertFalse(app.descendants(matching: .any)["school-sign-in-error"].exists)
        XCTAssertFalse(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "incorrect")).firstMatch.exists)
        XCTAssertTrue(app.buttons["school-sign-in-continue"].exists)
        XCTAssertFalse(app.buttons["school-sign-in"].exists)

        let password = app.secureTextFields["school-sign-in-password"]
        password.tap(); password.typeText("x")
        XCTAssertFalse(setup.exists)
        XCTAssertFalse(app.buttons["school-sign-in-continue"].exists)
        XCTAssertTrue(app.buttons["school-sign-in"].waitForExistence(timeout: 5))
    }

    func testIncompleteEmailIsExplainedAfterLeavingItsFieldAndClearsWhenCorrected() {
        let app = launch("sign-in")
        let email = app.textFields["school-sign-in-email"]
        XCTAssertTrue(email.waitForExistence(timeout: 15))
        XCTAssertFalse(message("Complète ton adresse e-mail avec @.", in: app).exists)
        // Sur iPhone, clavier ouvert, la barre d'actions couvre le champ mot de passe : on le rejoint par Suivant,
        // comme au clavier, plutôt que par un appui qui toucherait « Se connecter ».
        email.tap(); email.typeText("camille\n")
        let password = app.secureTextFields["school-sign-in-password"]
        XCTAssertTrue(message("Complète ton adresse e-mail avec @.", in: app).waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertFalse(app.buttons["school-sign-in"].isEnabled)
        email.tap(); email.typeText("@example.test\n")
        XCTAssertFalse(message("Complète ton adresse e-mail avec @.", in: app).exists, app.debugDescription)
        XCTAssertTrue(message("Saisis ton mot de passe.", in: app).waitForExistence(timeout: 5), app.debugDescription)
        password.typeText("x")
        XCTAssertTrue(app.buttons["school-sign-in"].isEnabled)
    }

    private func message(_ label: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", label)).firstMatch
    }

    private func launch(_ screen: String) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["DRIVY_VISUAL_SCREEN"] = screen
        app.launchArguments = ["-AppleLanguages", "(fr)", "-AppleLocale", "fr_CH"]
        app.launch()
        return app
    }
}
