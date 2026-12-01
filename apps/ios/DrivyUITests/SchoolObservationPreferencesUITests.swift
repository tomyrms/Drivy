import XCTest
import UIKit
import Vision

/// Les scénarios passent par la racine authentifiée, avec les mêmes gestes sur les deux familles de simulateurs.
@MainActor final class SchoolObservationPreferencesUITests: XCTestCase {
    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    func testAccountPreferencesReadOnAnotherDevice() {
        let app = launch("handoff")
        choose("École A", in: app)
        openPreferences(app)
        if UIDevice.current.userInterfaceIdiom == .phone {
            flip(switchTheme("vehicle", in: app), in: app)
            waitForCount("3 affichés sur 18", in: app)
            dragTheme("vehicle", below: "observation", in: app)
            flip(smart(app), in: app)
        }
        XCTAssertEqual(smart(app).value as? String, "1")
        XCTAssertEqual(switchTheme("vehicle", in: app).value as? String, "0")
        assertOrder(["observation", "vehicle", "right-priority"], in: app)
        assertPreview(["Signalisation", "Priorité à droite", "Observation et contrôles"], in: app)
        capture(app, "r08-meme-compte-ecole-a")
        if UIDevice.current.userInterfaceIdiom == .pad {
            changeSchool(to: "École B", in: app)
            openPreferences(app)
            XCTAssertEqual(smart(app).value as? String, "1")
            assertOrder(["observation", "vehicle", "right-priority"], in: app)
            assertPreview(["Signalisation", "Priorité à droite", "Maîtrise du véhicule"], in: app)
            capture(app, "r08-meme-compte-ecole-b")
        }
    }

    func testAccountsAndSchoolsKeepTheirOwnState() {
        let app = launch("schools")
        choose("École A", in: app)
        openPreferences(app)
        flip(switchTheme("vehicle", in: app), in: app)
        waitForCount("3 affichés sur 18", in: app)
        dragTheme("vehicle", below: "observation", in: app)
        assertOrder(["observation", "vehicle", "right-priority"], in: app)
        flip(smart(app), in: app)
        assertPreview(["Signalisation", "Priorité à droite", "Observation et contrôles"], in: app)
        capture(app, "r08-ecole-libre")

        changeSchool(to: "École B", in: app)
        openPreferences(app)
        XCTAssertTrue(element("observation-themes-managed", in: app).waitForExistence(timeout: 10))
        XCTAssertEqual(smart(app).value as? String, "1")
        XCTAssertTrue(app.switches.matching(identifier: themeID("vehicle")).allElementsBoundByIndex.isEmpty)
        assertOrder(["observation", "vehicle", "right-priority"], in: app)
        let managedVehicle = element(themeID("vehicle"), in: app)
        XCTAssertEqual(managedVehicle.label, "Maîtrise du véhicule")
        XCTAssertEqual(managedVehicle.value as? String, "Position 2 sur 18")
        assertPreview(["Signalisation", "Priorité à droite", "Maîtrise du véhicule"], in: app)
        let learning = app.buttons["observation-learning-reset"]
        XCTAssertTrue(scrollTo(learning, in: preferences(app)))
        XCTAssertTrue(learning.isEnabled)
        XCTAssertFalse(app.buttons["observation-themes-reset-all"].exists)
        learning.tap()
        let confirmation = app.alerts["Recommencer l’apprentissage ?"]
        XCTAssertTrue(confirmation.waitForExistence(timeout: 5))
        confirmation.buttons.matching(identifier: "observation-learning-confirm-reset").firstMatch.tap()
        assertPreview(["Maîtrise du véhicule", "Priorité à droite", "Signalisation"], in: app)
        capture(app, "r08-ecole-imposee")

        changeSchool(to: "École A", in: app)
        openPreferences(app)
        XCTAssertEqual(smart(app).value as? String, "1")
        XCTAssertEqual(switchTheme("vehicle", in: app).value as? String, "0")
        assertPreview(["Observation et contrôles", "Priorité à droite", "Signalisation"], in: app)
        flip(smart(app), in: app)
        assertOrder(["observation", "vehicle", "right-priority"], in: app)

        goBack(from: "Signalements", to: "Paramètres", in: app)
        let logout = app.buttons["school-sign-out"]
        XCTAssertTrue(scrollTo(logout, in: element("staff-settings-list", in: app)))
        logout.tap()
        let email = app.textFields["school-sign-in-email"]
        XCTAssertTrue(email.waitForExistence(timeout: 15))
        email.tap()
        email.typeText("moniteur-b@example.invalid")
        let password = app.secureTextFields["school-sign-in-password"]
        password.tap()
        password.typeText(UUID().uuidString)
        app.buttons["school-sign-in"].tap()
        dismissPasswordPrompt(app, timeout: 8)
        XCTAssertTrue(email.waitForNonExistence(timeout: 15), app.debugDescription)

        openPreferences(app)
        XCTAssertEqual(smart(app).value as? String, "1")
        XCTAssertEqual(switchTheme("vehicle", in: app).value as? String, "1")
        assertOrder(["vehicle", "observation", "right-priority"], in: app)
        // B garde le classement appris que A vient de remettre à zéro.
        assertPreview(["Signalisation", "Priorité à droite", "Observation et contrôles", "Maîtrise du véhicule"], in: app)
    }

    func testOfflineWriteIsRejectedWhenSchoolImposesVisibilityThenPersonalChoicesReturn() {
        let run = UUID()
        let app = launch("transition", run: run)
        openPreferences(app)
        flip(switchTheme("vehicle", in: app), in: app)
        waitForCount("3 affichés sur 18", in: app)
        dragTheme("vehicle", below: "observation", in: app)
        app.terminate()

        let offline = launch("offline", run: run)
        openPreferences(offline)
        waitForCount("3 affichés sur 18", in: offline)
        XCTAssertEqual(switchTheme("vehicle", in: offline).value as? String, "0")
        assertOrder(["observation", "vehicle", "right-priority"], in: offline)
        assertPreview(["Observation et contrôles", "Priorité à droite", "Signalisation"], in: offline)
        offline.terminate()

        let reconnected = launch("transition", run: run)
        openPreferences(reconnected)
        flip(switchTheme("observation", in: reconnected), in: reconnected)
        let error = reconnected.staticTexts["Réglage non enregistré. Vérifie ta connexion puis réessaie."]
        XCTAssertTrue(error.waitForExistence(timeout: 10))
        XCTAssertEqual(switchTheme("observation", in: reconnected).value as? String, "1")
        capture(reconnected, "r08-hors-ligne-non-enregistre")
        reconnected.buttons["school-error-retry"].tap()
        let notice = reconnected.staticTexts["L’école impose désormais l’affichage des signalements. Voici ce qui est enregistré."]
        XCTAssertTrue(notice.waitForExistence(timeout: 10))
        XCTAssertTrue(error.waitForNonExistence(timeout: 5))
        waitForCount("4 affichés sur 18", in: reconnected)
        XCTAssertFalse(reconnected.switches[themeID("vehicle")].exists)
        dragTheme("right-priority", below: "signage", in: reconnected)
        assertOrder(["observation", "vehicle", "signage", "right-priority"], in: reconnected)
        flip(smart(reconnected), in: reconnected)
        assertPreview(["Signalisation", "Priorité à droite", "Observation et contrôles", "Maîtrise du véhicule"], in: reconnected)
        flip(smart(reconnected), in: reconnected)
        assertPreview(["Observation et contrôles", "Maîtrise du véhicule", "Signalisation", "Priorité à droite"], in: reconnected)

        // Synchronisation par une nouvelle ouverture de Signalements, comme en revenant du portail.
        goBack(from: "Signalements", to: "Paramètres", in: reconnected)
        foreground(reconnected)
        enterPreferences(reconnected)
        waitForCount("3 affichés sur 18", in: reconnected)
        XCTAssertTrue(element("observation-themes-managed", in: reconnected).waitForNonExistence(timeout: 5))
        XCTAssertEqual(switchTheme("vehicle", in: reconnected).value as? String, "0")
        XCTAssertEqual(switchTheme("observation", in: reconnected).value as? String, "1")
        assertOrder(["observation", "vehicle", "signage", "right-priority"], in: reconnected)

        let reset = reconnected.buttons["observation-themes-reset-all"]
        XCTAssertTrue(scrollTo(reset, in: preferences(reconnected)))
        reset.tap()
        let confirmation = reconnected.alerts["Rétablir l’ordre et la visibilité ?"]
        XCTAssertTrue(confirmation.waitForExistence(timeout: 5))
        XCTAssertTrue(confirmation.staticTexts["Ton ordre et ton affichage reviennent à ceux de l’école. Cela ne change que ton compte."].exists)
        confirmation.buttons.matching(identifier: "observation-themes-confirm-reset").firstMatch.tap()
        assertPreview(["Maîtrise du véhicule", "Observation et contrôles", "Priorité à droite", "Signalisation"], in: reconnected)
    }

    func testPaletteStaysInPlaceDuringRemoteChangeAndAfterRestart() {
        let run = UUID()
        let app = launch("lesson", run: run)
        openPreferences(app)
        assertPreview(["Maîtrise du véhicule", "Observation et contrôles", "Priorité à droite", "Signalisation"], in: app)
        backToProfile(app)
        tab("Aujourd’hui", in: app).tap()
        openLessonPalette(app)
        let original = ["Maîtrise du véhicule", "Observation et contrôles", "Priorité à droite", "Signalisation"]
        assertPalette(original, in: app)
        let first = app.buttons["live-observation-theme-Maîtrise du véhicule"]
        let position = first.frame
        foreground(app)
        assertPalette(original, in: app)
        XCTAssertEqual(first.frame, position)
        XCTAssertFalse(app.buttons["live-observation-theme-Céder le passage"].exists)
        capture(app, "r08-palette-pendant-lecon")
        app.terminate()

        // Au redémarrage le service des préférences ne répond plus : l’aperçu prouve que la nouvelle version est
        // arrivée et a été mise en cache pendant que la première palette était ouverte.
        let resumed = launch("lessonOffline", run: run)
        openPreferences(resumed)
        assertPreview(["Céder le passage", "Signalisation", "Priorité à droite", "Observation et contrôles", "Maîtrise du véhicule"], in: resumed)
        backToProfile(resumed)
        tab("Aujourd’hui", in: resumed).tap()
        openLessonPalette(resumed)
        assertPalette(original + ["Céder le passage"], in: resumed)
        capture(resumed, "r08-palette-apres-reprise")
    }

    func testLegacyChoicesAreOfferedInPreferencesAndNeverDuringTheLesson() {
        let app = launch("adoption")
        openLessonPalette(app)
        assertPalette(["Maîtrise du véhicule", "Observation et contrôles", "Priorité à droite", "Signalisation"], in: app)
        XCTAssertFalse(app.buttons["Ancienne école B"].exists)
        app.terminate()
        app.launch()
        openPreferences(app)
        let legacy = app.buttons["Ancienne école B"]
        XCTAssertTrue(legacy.waitForExistence(timeout: 10), app.debugDescription)
        legacy.tap()
        assertPreview(["Signalisation", "Priorité à droite", "Maîtrise du véhicule"], in: app)
        XCTAssertEqual(smart(app).value as? String, "1")
        goBack(from: "Signalements", to: "Paramètres", in: app)
        enterPreferences(app)
        XCTAssertFalse(legacy.exists)
        assertPreview(["Signalisation", "Priorité à droite", "Maîtrise du véhicule"], in: app)
    }

    func testLearnerDoesNotSeeObservationPreferences() {
        let app = launch("learner")
        openSettings(app, gearID: "profile-open-settings")
        XCTAssertTrue(app.navigationBars["Paramètres"].exists)
        XCTAssertFalse(scrollTo(element("profile-observation-themes", in: app),
            in: element("learner-settings-list", in: app)))
    }

    func testLabelsTraitsReadingOrderAndAccessibleTextSizes() throws {
        let normal = launch("accessibility", textSize: "L")
        openPreferences(normal)
        let standardHeight = switchTheme("observation", in: normal).frame.height
        normal.terminate()
        try verifyAccessibility(size: "AccessibilityM", minimumRowHeight: standardHeight)
    }

    func testMaximumAccessibleTextSize() throws {
        try verifyAccessibility(size: "AccessibilityXXXL", minimumRowHeight: 44)
    }

    private func verifyAccessibility(size: String, minimumRowHeight: CGFloat) throws {
        let app = launch("accessibility", textSize: size)
        openPreferences(app)
        capture(app, "r08-signalements-\(size)")
        let smartSwitch = smart(app)
        XCTAssertEqual(smartSwitch.label, "Classement intelligent")
        XCTAssertEqual(smartSwitch.value as? String, "0")
        let title = switchTheme("vehicle", in: app)
        XCTAssertEqual(title.label, "Maîtrise du véhicule")
        XCTAssertEqual(title.value as? String, "1")
        XCTAssertTrue(scrollTo(switchTheme("observation", in: app), in: preferences(app)))
        XCTAssertGreaterThan(switchTheme("observation", in: app).frame.height, minimumRowHeight)
        assertOrder(["vehicle", "observation"], in: app)
        let speed = switchTheme("speed", in: app)
        XCTAssertTrue(scrollTo(speed, in: preferences(app)))
        XCTAssertEqual(speed.label, "Vitesse")
        XCTAssertGreaterThanOrEqual(speed.frame.height, 44)
        // Mesurer le texte rendu. L’audit générique de rognage signalait un élément sans référence,
        // y compris quand le libellé était entier à l’écran.
        let screenshot = capture(app, "r08-vitesse-\(size)")
        let image = try XCTUnwrap(screenshot.image.cgImage)
        let recognition = VNRecognizeTextRequest()
        recognition.recognitionLanguages = ["fr-FR"]
        try VNImageRequestHandler(cgImage: image, options: [:]).perform([recognition])
        let lines = recognition.results?.compactMap { $0.topCandidates(1).first?.string } ?? []
        XCTAssertTrue(lines.contains("Vitesse"), "Le libellé Vitesse doit tenir sur une ligne. Texte reconnu : \(lines)")

        let reset = app.buttons["observation-learning-reset"]
        XCTAssertTrue(scrollTo(reset, in: preferences(app)))
        XCTAssertEqual(reset.label, "Recommencer l’apprentissage du classement intelligent")
        XCTAssertGreaterThanOrEqual(reset.frame.height, 44)
        if UIDevice.current.userInterfaceIdiom == .phone {
            let tabs = app.tabBars.firstMatch
            if reset.frame.maxY > tabs.frame.minY { preferences(app).swipeUp(velocity: .slow) }
            XCTAssertLessThanOrEqual(reset.frame.maxY, tabs.frame.minY, "L’action doit rester lisible au-dessus des onglets.")
        }
        capture(app, "r08-actions-\(size)")
        reset.tap()
        let alert = app.alerts["Recommencer l’apprentissage ?"]
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        capture(app, "r08-confirmation-\(size)")
        XCTAssertTrue(alert.buttons["Annuler"].isHittable)
        let confirm = alert.buttons.matching(identifier: "observation-learning-confirm-reset").firstMatch
        XCTAssertTrue(confirm.isHittable, alert.debugDescription)
        XCTAssertEqual(confirm.label, "Recommencer")
        alert.buttons["Annuler"].tap()
        try app.performAccessibilityAudit(for: [.sufficientElementDescription, .trait]) { issue in
            print("Audit accessibilité \(size) : \(issue.detailedDescription) \(issue.element?.debugDescription ?? "élément indisponible")")
            return false
        }
    }

    // MARK: Gestes et assertions

    private func launch(_ scenario: String, run: UUID = UUID(), textSize: String = "L") -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["DRIVY_OBSERVATION_ROOT_SCENARIO"] = scenario
        app.launchEnvironment["DRIVY_OBSERVATION_ROOT_RUN"] = run.uuidString
        app.launchArguments = ["-AppleLanguages", "(fr)", "-AppleLocale", "fr_CH", "-drivy.appearance", "light",
            "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategory\(textSize)"]
        app.launch()
        return app
    }

    private func openSettings(_ app: XCUIApplication, gearID: String = "profile-settings") {
        let profile = tab("Profil", in: app)
        XCTAssertTrue(profile.waitForExistence(timeout: 25), app.debugDescription)
        let gear = app.buttons[gearID]
        // Sur un iPad saturé, l’alerte du mot de passe est arrivée plus de 8 s après la connexion et masquait les
        // onglets, et un tap synthétisé après une lecture de l’arbre de 60 s n’a pas changé d’onglet : réessayer.
        for _ in 0..<3 where !gear.exists {
            dismissPasswordPrompt(app, timeout: 0)
            let ready = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in profile.isHittable }, object: nil)
            guard XCTWaiter.wait(for: [ready], timeout: 15) == .completed else { continue }
            profile.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            if gear.waitForExistence(timeout: 10) { break }
        }
        XCTAssertTrue(gear.waitForExistence(timeout: 10), app.debugDescription)
        gear.tap()
    }

    /// Le système peut proposer d’enregistrer le mot de passe synthétique : feuille sur iPhone, alerte sur iPad.
    private func dismissPasswordPrompt(_ app: XCUIApplication, timeout: TimeInterval) {
        let notNow = NSPredicate(format: "label IN %@", ["Not Now", "Plus tard", "Pas maintenant"])
        let prompts = [app.sheets.buttons.matching(notNow).firstMatch, app.alerts.buttons.matching(notNow).firstMatch]
        if timeout > 0 {
            let prompted = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in prompts.contains { $0.exists } }, object: nil)
            _ = XCTWaiter.wait(for: [prompted], timeout: timeout)
        }
        prompts.first { $0.exists }?.tap()
    }

    private func openPreferences(_ app: XCUIApplication) {
        openSettings(app)
        enterPreferences(app)
    }

    private func enterPreferences(_ app: XCUIApplication) {
        let link = element("profile-observation-themes", in: app)
        XCTAssertTrue(scrollTo(link, in: element("staff-settings-list", in: app)), app.debugDescription)
        // Sur l’iPhone SE, un tap sur le lien visible n’a pas ouvert l’écran : réessayer tant qu’il reste affiché.
        for _ in 0..<3 {
            link.tap()
            if smart(app).waitForExistence(timeout: 10) || !link.isHittable { break }
        }
        XCTAssertTrue(smart(app).waitForExistence(timeout: 15), app.debugDescription)
    }

    private func backToProfile(_ app: XCUIApplication) {
        goBack(from: "Signalements", to: "Paramètres", in: app)
        goBack(from: "Paramètres", to: "Profil", in: app)
    }

    /// Un retour tapé pendant la fermeture d’une feuille n’atteint pas le bouton : attendre l’écran d’arrivée.
    private func goBack(from title: String, to destination: String, in app: XCUIApplication,
                        file: StaticString = #filePath, line: UInt = #line) {
        let arrival = app.navigationBars[destination]
        for _ in 0..<2 {
            let back = app.navigationBars[title].buttons[destination]
            guard back.waitForExistence(timeout: 10) else { break }
            let hittable = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in back.isHittable }, object: nil)
            _ = XCTWaiter.wait(for: [hittable], timeout: 10)
            back.tap()
            if arrival.waitForExistence(timeout: 10) { return }
        }
        XCTFail("Retour vers \(destination) sans effet. \(app.debugDescription)", file: file, line: line)
    }

    private func changeSchool(to school: String, in app: XCUIApplication) {
        backToProfile(app)
        let change = app.buttons["school-change-school"]
        XCTAssertTrue(scrollTo(change, in: app.collectionViews["profile-list"]), app.debugDescription)
        change.tap()
        choose(school, in: app)
    }

    private func choose(_ school: String, in app: XCUIApplication) {
        let choice = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS %@",
            "school-choice-", school)).firstMatch
        XCTAssertTrue(choice.waitForExistence(timeout: 15), app.debugDescription)
        choice.tap()
    }

    private func tab(_ name: String, in app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(identifier: name).firstMatch
    }

    private func preferences(_ app: XCUIApplication) -> XCUIElement {
        app.collectionViews["observation-themes"]
    }

    private func smart(_ app: XCUIApplication) -> XCUIElement { app.switches["observation-ranking-smart"] }
    private func themeID(_ key: String) -> String { "observation-theme-\(key)" }
    private func switchTheme(_ key: String, in app: XCUIApplication) -> XCUIElement { app.switches[themeID(key)] }

    private func flip(_ row: XCUIElement, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let bounds = row.frame
        // SwiftUI expose la rangée étiquetée et l’interrupteur visuel séparément. Le toucher vise le contrôle.
        let switches = app.switches.matching(NSPredicate(format: "identifier == %@", ""))
        guard let control = switches.allElementsBoundByIndex.first(where: { bounds.contains($0.frame) && $0.frame != bounds }) else {
            return XCTFail("Interrupteur introuvable dans la rangée \(row.label). \(app.debugDescription)", file: file, line: line)
        }
        control.tap()
    }

    private func element(_ id: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    private func waitForCount(_ text: String, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let counter = app.staticTexts["observation-themes-count"]
        XCTAssertTrue(counter.waitForExistence(timeout: 12), file: file, line: line)
        wait(for: NSPredicate(format: "label == %@", text), on: counter, file: file, line: line)
    }

    private func assertOrder(_ keys: [String], in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let expected = keys.map(themeID)
        // La requête native renvoie les rangées dans l'ordre de la hiérarchie d'accessibilité.
        // Comparer les rangées dans une seule image de l’arbre, même quand le simulateur sature après le glisser.
        do {
            let snapshot = try preferences(app).snapshot()
            let order = identifiers(in: snapshot, matching: Set(expected))
            XCTAssertEqual(order, expected, app.debugDescription, file: file, line: line)
        } catch {
            XCTFail("Lecture de l’arborescence des signalements impossible : \(error)", file: file, line: line)
        }
    }

    private func identifiers(in snapshot: any XCUIElementSnapshot, matching ids: Set<String>) -> [String] {
        if ids.contains(snapshot.identifier) { return [snapshot.identifier] }
        return snapshot.children.flatMap { identifiers(in: $0, matching: ids) }
    }

    private func dragTheme(_ source: String, below target: String, in app: XCUIApplication,
                           file: StaticString = #filePath, line: UInt = #line) {
        let saving = element("observation-themes-saving", in: app)
        let expected = [themeID(target), themeID(source)]
        // Un simulateur saturé peut perdre un appui long : le geste est rejoué une fois depuis les positions relues.
        for _ in 0..<2 {
            XCTAssertTrue(saving.waitForNonExistence(timeout: 12), file: file, line: line)
            let row = element(themeID(source), in: app)
            let destination = element(themeID(target), in: app)
            XCTAssertTrue(row.isHittable && destination.isHittable, app.debugDescription, file: file, line: line)
            let rowY = row.frame.midY
            let handles = app.buttons.matching(NSPredicate(format: "label MATCHES[c] %@", "(reorder|réorgani|réordonn|déplac).*")).allElementsBoundByIndex
            guard let handle = handles.first(where: { abs($0.frame.midY - rowY) < 18 }) else {
                return XCTFail("Poignée de déplacement introuvable. \(app.debugDescription)", file: file, line: line)
            }
            // Le centre de la rangée déplacée doit franchir nettement celui de la cible, sans atteindre la suivante.
            let landing = destination.frame
            let end = app.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: handle.frame.midX, dy: landing.midY + landing.height * 0.4))
            handle.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 0.8,
                thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.5)
            XCTAssertTrue(saving.waitForNonExistence(timeout: 12), file: file, line: line)
            if (try? identifiers(in: preferences(app).snapshot(), matching: Set(expected))) == expected { break }
        }
        assertOrder([target, source], in: app, file: file, line: line)
    }

    private func assertPreview(_ names: [String], in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let button = app.buttons["observation-themes-preview"]
        XCTAssertTrue(button.waitForExistence(timeout: 10), file: file, line: line)
        button.tap()
        let grid = app.otherElements["observation-themes-preview-grid"]
        XCTAssertTrue(grid.waitForExistence(timeout: 12), app.debugDescription, file: file, line: line)
        XCTAssertEqual(grid.label, "Aperçu de la grille", file: file, line: line)
        wait(for: NSPredicate(format: "value == %@", names.joined(separator: ", ")), on: grid, file: file, line: line)
        app.navigationBars["Aperçu"].buttons["Fermer"].tap()
        XCTAssertTrue(grid.waitForNonExistence(timeout: 10), app.debugDescription, file: file, line: line)
    }

    private func openLessonPalette(_ app: XCUIApplication) {
        let lesson = app.buttons["today-continue-lesson"]
        XCTAssertTrue(lesson.waitForExistence(timeout: 25), app.debugDescription)
        lesson.tap()
        XCTAssertTrue(app.navigationBars["Leçon"].waitForExistence(timeout: 15), app.debugDescription)
        let observations = app.buttons["lesson-private-observations"]
        XCTAssertTrue(scrollTo(observations, in: app.collectionViews.firstMatch), app.debugDescription)
        observations.tap()
        let signal = app.buttons["school-observation-signal"]
        XCTAssertTrue(signal.waitForExistence(timeout: 20), app.debugDescription)
        signal.tap()
    }

    private func assertPalette(_ names: [String], in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let tiles = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "live-observation-theme-"))
        XCTAssertTrue(tiles.firstMatch.waitForExistence(timeout: 10), app.debugDescription, file: file, line: line)
        XCTAssertEqual(tiles.allElementsBoundByIndex.map(\.identifier), names.map { "live-observation-theme-\($0)" },
            app.debugDescription, file: file, line: line)
    }

    /// Atteignable ne suffit pas : une rangée coupée par le bord de l’écran l’est déjà. Elle doit tenir dans la liste.
    /// Aux plus grandes tailles de texte sur iPhone SE, un balayage franchissait la rangée et la liste finissait en bas :
    /// le défilement avance d’un tiers de liste, sans élan, et revient en arrière si la rangée est déjà passée.
    private func scrollTo(_ element: XCUIElement, in list: XCUIElement) -> Bool {
        guard list.waitForExistence(timeout: 10) else { return false }
        func visible() -> Bool {
            element.exists && element.isHittable && list.frame.insetBy(dx: -1, dy: -1).contains(element.frame)
        }
        for _ in 0..<16 {
            if visible() { return true }
            let passed = element.exists && element.frame.midY < list.frame.midY
            let (from, to): (CGFloat, CGFloat) = passed ? (0.35, 0.65) : (0.65, 0.35)
            list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: from)).press(forDuration: 0.05,
                thenDragTo: list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: to)),
                withVelocity: .slow, thenHoldForDuration: 0.2)
        }
        return visible()
    }

    private func foreground(_ app: XCUIApplication) {
        XCUIDevice.shared.press(.home)
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: 10) || app.state == .runningBackgroundSuspended)
        app.activate()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10))
    }

    /// Sur un iPad saturé, une seule lecture de l’arbre a dépassé 10 s : l’attente expirait avant d’avoir évalué la
    /// condition, alors que l’aperçu montrait déjà la bonne grille.
    private func wait(for predicate: NSPredicate, on element: XCUIElement, file: StaticString, line: UInt) {
        let condition = XCTNSPredicateExpectation(predicate: predicate, object: element)
        XCTAssertEqual(XCTWaiter.wait(for: [condition], timeout: 30), .completed, element.debugDescription, file: file, line: line)
    }

    @discardableResult private func capture(_ app: XCUIApplication, _ name: String) -> XCUIScreenshot {
        let screenshot = app.screenshot()
        let photo = XCTAttachment(screenshot: screenshot)
        photo.name = name
        photo.lifetime = .keepAlways
        add(photo)
        return screenshot
    }
}
