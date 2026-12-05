import XCTest

@MainActor final class FieldFlowTests: XCTestCase {
    func testNewSchoolWithGPSDisabledExplainsTheExplicitStartWithoutGPS() {
        continueAfterFailure = false
        let app = launch("start-now-gps-disabled", appearance: "light")
        let start = app.buttons["start-now-confirm"]
        XCTAssertTrue(start.waitForExistence(timeout: 20), app.debugDescription)
        waitUntilEnabled(start, in: app)
        // Depuis la simplification du 28 octobre (épic 253), un seul libellé : le départ annonce la leçon, pas le parcours GPS.
        XCTAssertEqual(start.label, "Démarrer la leçon")
        XCTAssertTrue(app.descendants(matching: .any)["gps-unavailable-notice"].exists, app.debugDescription)
        XCTAssertTrue(app.buttons["Actualiser les accès"].exists, app.debugDescription)
        XCTAssertFalse(app.buttons["Accepter le GPS"].exists)
        XCTAssertFalse(app.buttons["lesson-complete"].exists)
        capture(app, name: "start-now-gps-disabled")

        start.tap()
        XCTAssertTrue(app.buttons["lesson-complete"].waitForExistence(timeout: 20), app.debugDescription)
        XCTAssertTrue(start.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["gps-unavailable-notice"].exists)
        XCTAssertFalse(app.buttons["lesson-prepare-gps"].exists)
        XCTAssertFalse(app.buttons["capture-signal-observation"].exists)
    }

    func testStartWithoutAnAnswerKeepsGPSPreparationAvailableFromTheLesson() {
        continueAfterFailure = false
        let app = launch("start-now-gps-permission")
        let allow = app.buttons["Accepter le GPS"]
        XCTAssertTrue(allow.waitForExistence(timeout: 20), app.debugDescription)
        let start = app.buttons["start-now-confirm"]
        waitUntilEnabled(start, in: app)
        XCTAssertEqual(start.label, "Démarrer la leçon")
        XCTAssertFalse(app.descendants(matching: .any)["gps-unavailable-notice"].exists)
        XCTAssertFalse(app.buttons["lesson-complete"].exists)

        start.tap()
        let prepare = app.buttons["lesson-prepare-gps"]
        XCTAssertTrue(prepare.waitForExistence(timeout: 20), app.debugDescription)
        XCTAssertEqual(prepare.label, "Démarrer le trajet")
        XCTAssertTrue(app.buttons["lesson-complete"].exists)
        prepare.tap()
        XCTAssertTrue(app.navigationBars["Démarrer le trajet"].waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(allow.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(app.buttons["Refuser le GPS"].exists)
        // Le bouton « continuer sans GPS » de la préparation a disparu avec l'épic 253 : le choix se fait par les deux cartes.
        capture(app, name: "start-now-gps-choice-from-lesson")
        // La préparation attend un accord : ce contrôle n’émet ni autorisation signée ni point.
        XCTAssertFalse(app.buttons["capture-signal-observation"].exists)
    }

    func testAKnownGPSChoiceIsReusedInACompactCardWithoutTheQuestion() {
        continueAfterFailure = false
        let app = launch("start-now-gps-known", appearance: "dark")
        let start = app.buttons["start-now-confirm"]
        XCTAssertTrue(start.waitForExistence(timeout: 20), app.debugDescription)
        waitUntilEnabled(start, in: app)
        // Choix général valide déjà enregistré : ni cartes de choix ni panneau « Accord GPS », le bouton l’annonce.
        XCTAssertEqual(start.label, "Démarrer la leçon")
        XCTAssertFalse(app.buttons["Accepter le GPS"].exists)
        XCTAssertFalse(app.buttons["Refuser le GPS"].exists)
        XCTAssertFalse(app.staticTexts["Accord GPS"].exists)
        let change = app.buttons["start-now-gps-change"]
        XCTAssertTrue(change.exists, app.debugDescription)
        XCTAssertEqual(change.label, "Modifier le choix GPS")
        // Carte flottante : la carte ne remplit pas l’écran.
        let close = app.buttons["floating-card-close"]
        XCTAssertTrue(close.exists, app.debugDescription)
        XCTAssertLessThan(start.frame.maxY - close.frame.minY, app.frame.height * 0.7)
        capture(app, name: "start-now-gps-known")

        // Changer d’avis reste possible et n’enregistre rien avant le départ.
        change.tap()
        let refuse = app.buttons["Refuser le GPS"]
        XCTAssertTrue(refuse.waitForExistence(timeout: 5), app.debugDescription)
        for _ in 0..<3 where !refuse.isHittable { app.swipeUp() }
        refuse.tap()
        waitUntilEnabled(start, in: app)
        XCTAssertEqual(start.label, "Démarrer la leçon")
        XCTAssertTrue(change.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["lesson-complete"].exists)
    }

    func testChoosingGPSRequestsPermissionAndExplainsItsRefusal() {
        continueAfterFailure = false
        let app = launch("start-now-gps-permission")
        let allow = app.buttons["Accepter le GPS"]
        XCTAssertTrue(allow.waitForExistence(timeout: 20), app.debugDescription)
        waitUntilEnabled(allow, in: app)
        for _ in 0..<3 where !allow.isHittable { app.swipeUp() }
        allow.tap()
        let start = app.buttons["start-now-confirm"]
        waitUntilEnabled(start, in: app)
        XCTAssertEqual(start.label, "Démarrer la leçon")
        XCTAssertFalse(app.buttons["lesson-complete"].exists)
        capture(app, name: "start-now-gps-chosen")

        start.tap()
        // Le double de permission refuse uniquement quand requestPermission est appelé. Ce message
        // confirme que le parcours a demandé l’autorisation ; il ne qualifie pas l’alerte système d’iOS.
        XCTAssertTrue(app.staticTexts["La localisation n’est pas autorisée pour Drivy. Vérifie la fiche de la leçon."]
            .waitForExistence(timeout: 20), app.debugDescription)
        XCTAssertTrue(app.buttons["lesson-prepare-gps"].waitForExistence(timeout: 20), app.debugDescription)
        XCTAssertTrue(app.buttons["lesson-complete"].exists)
        XCTAssertFalse(app.buttons["capture-signal-observation"].exists)
        capture(app, name: "start-now-gps-permission-refused")
    }

    func testLeavingLiveThroughTheExitButtonKeepsTheStartedLessonWithoutCancellingIt() {
        continueAfterFailure = false
        let app = launch("live", appearance: "light")
        let signal = app.buttons["capture-signal-observation"]
        XCTAssertTrue(signal.waitForExistence(timeout: 20), app.debugDescription)
        XCTAssertFalse(app.buttons["Revenir à la leçon"].exists)
        // Plein écran (#60) : aucune barre d’onglets pendant le trajet.
        XCTAssertFalse(app.tabBars.buttons["Agenda"].exists)
        app.buttons["capture-more"].tap()
        // #61 (décision du porteur, 21 octobre 2026) : une leçon commencée s’annule depuis ce menu ; sortir ne l’annule pas.
        XCTAssertTrue(app.buttons["Voir la leçon"].waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(app.buttons["capture-cancel-lesson"].exists, app.debugDescription)
        app.tap()
        // Sortie à côté des trois points : la leçon et le GPS continuent, les onglets reviennent.
        let exit = app.buttons["capture-minimize"]
        XCTAssertTrue(exit.waitForExistence(timeout: 5), app.debugDescription)
        exit.tap()
        XCTAssertTrue(signal.waitForNonExistence(timeout: 5))
        nativeTab("Agenda", in: app).tap()
        // L’accessoire de la barre d’onglets (iOS 26) expose le conteneur comme « Other » et le bouton sans identifiant.
        let back = app.descendants(matching: .any)["capture-return"]
        XCTAssertTrue(back.waitForExistence(timeout: 5), app.debugDescription)
        capture(app, name: "retour-trajet-clair")
        back.tap()
        XCTAssertTrue(signal.waitForExistence(timeout: 5))
        XCTAssertTrue(signal.isEnabled)
    }

    func testMinimizedLiveCaptureStaysReachableInLargeTextAndDarkAppearance() {
        let app = launch("live", largeText: true, appearance: "dark")
        defer { app.terminate() }
        let exit = app.buttons["capture-minimize"]
        XCTAssertTrue(exit.waitForExistence(timeout: 20), app.debugDescription)
        exit.tap()
        nativeTab("Agenda", in: app).tap()
        let back = app.descendants(matching: .any)["capture-return"]
        XCTAssertTrue(back.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(back.isHittable)
        let namedReturn = app.buttons.matching(NSPredicate(format: "value == %@", "Camille de la Fontaine des Prés")).firstMatch
        XCTAssertTrue(namedReturn.waitForExistence(timeout: 5), app.debugDescription)
        capture(app, name: "retour-trajet-grand-texte-sombre")
        back.tap()
        XCTAssertTrue(app.buttons["capture-signal-observation"].waitForExistence(timeout: 10))
    }

    func testObservationActionsAndStatusStayReadableInLargeText() {
        var regularStatusHeight: CGFloat = 0
        for largeText in [false, true] {
            let appearance = largeText ? "dark" : "light"
            let app = launch("observations", largeText: largeText, appearance: appearance)
            let signal = app.buttons["school-observation-signal"]
            XCTAssertTrue(signal.waitForExistence(timeout: 20), app.debugDescription)
            XCTAssertEqual(signal.label, "Signaler")
            capture(app, name: "observations-\(appearance)")

            let actions = app.buttons["Actions pour l’observation : Insertion · bonne anticipation"]
            XCTAssertTrue(actions.waitForExistence(timeout: 10), app.debugDescription)
            actions.tap()
            let edit = app.buttons["Modifier"]
            XCTAssertTrue(edit.waitForExistence(timeout: 5), app.debugDescription)
            edit.tap()
            let positive = app.buttons["Point positif"]
            for _ in 0..<5 where !positive.exists || !positive.isHittable { app.swipeUp() }
            XCTAssertTrue(positive.isHittable, app.debugDescription)
            XCTAssertTrue(positive.isSelected)
            if largeText {
                XCTAssertGreaterThan(positive.frame.height, regularStatusHeight)
            } else {
                regularStatusHeight = positive.frame.height
            }
            capture(app, name: "observation-appréciation-\(appearance)")
            app.terminate()
        }
    }

    func testGPSChoiceShowsDocumentsOnDemandAndClosesAfterOneChoice() {
        let app = launch("gps-choice")
        let allow = app.buttons["recording-allow"]
        XCTAssertTrue(allow.waitForExistence(timeout: 20), app.debugDescription)
        XCTAssertFalse(app.staticTexts["Document de contrôle : le trajet sert à revoir la leçon avec l’élève et son moniteur. Les positions ne sont pas publiques."].exists)
        XCTAssertFalse(app.buttons["recording-review-choice"].exists)
        XCTAssertEqual(app.buttons["recording-notice-link"].label, "Confidentialité")
        app.buttons["recording-notice-link"].tap()
        XCTAssertTrue(app.staticTexts["Document de contrôle : le trajet sert à revoir la leçon avec l’élève et son moniteur. Les positions ne sont pas publiques."].waitForExistence(timeout: 5))
        XCTAssertTrue(app.navigationBars["Confidentialité"].exists)
        XCTAssertTrue(app.staticTexts["Document de contrôle : la durée de conservation et les modalités d’effacement sont fixées par l’école."].exists)
        capture(app, name: "gps-document")
        app.buttons["Fermer"].tap()
        XCTAssertTrue(allow.waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["field-choice-saved"].exists)
        allow.tap()
        XCTAssertTrue(app.staticTexts["field-choice-saved"].waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(allow.waitForNonExistence(timeout: 5))
    }

    func testAnObservationUsesAPreciseThemeAndAnExplicitStatus() {
        let app = launch("signal")
        let priority = app.buttons["live-observation-theme-Priorité à droite"]
        XCTAssertTrue(priority.waitForExistence(timeout: 20), app.debugDescription)
        XCTAssertTrue(app.buttons["live-observation-theme-Signalisation"].exists)
        capture(app, name: "signal-themes")
        priority.tap()
        let attention = app.buttons["live-observation-status-ATTENTION"]
        XCTAssertTrue(attention.waitForExistence(timeout: 5))
        XCTAssertTrue(attention.isEnabled)
        XCTAssertTrue(priority.exists && priority.isSelected)
        XCTAssertTrue(app.buttons["live-observation-theme-Signalisation"].exists)
        capture(app, name: "signal-status")
        attention.tap()
        XCTAssertTrue(app.staticTexts["field-observation-saved"].waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(attention.exists)
    }

    func testAnUnstartedLessonMustStartBeforeFinishingAndSavingItsReport() {
        continueAfterFailure = false
        let app = launch("lesson-finish")
        let finish = app.buttons["lesson-complete"]
        let start = app.buttons["lesson-start"]
        XCTAssertTrue(start.waitForExistence(timeout: 20), app.debugDescription)
        XCTAssertFalse(finish.exists)
        capture(app, name: "lesson-waiting-before-start")
        start.tap()
        XCTAssertTrue(finish.waitForExistence(timeout: 20), app.debugDescription)
        XCTAssertFalse(start.exists)
        finish.tap()
        let confirm = completionConfirmation(in: app)
        XCTAssertTrue(confirm.waitForExistence(timeout: 5), app.debugDescription)
        let save = app.buttons["lesson-save-report"]
        XCTAssertFalse(save.exists)
        let keepLesson = app.buttons["Poursuivre la leçon"]
        XCTAssertTrue(keepLesson.waitForExistence(timeout: 5), app.debugDescription)
        keepLesson.tap()
        XCTAssertTrue(confirm.waitForNonExistence(timeout: 5))
        XCTAssertTrue(finish.exists && finish.isEnabled)
        XCTAssertFalse(save.exists)
        XCTAssertFalse(app.staticTexts["field-lesson-closed"].exists)
        finish.tap()
        XCTAssertTrue(confirm.waitForExistence(timeout: 5), app.debugDescription)
        confirm.tap()
        // La rédaction s’ouvre sur sa première étape ; l’enregistrement est à la dernière.
        let next = app.buttons["lesson-report-next"]
        for _ in 0..<3 where !save.waitForExistence(timeout: 5) { if next.exists { next.tap() } }
        XCTAssertTrue(save.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(app.datePickers.count, 0)
        XCTAssertTrue(save.isEnabled)
        capture(app, name: "lesson-empty-report")
        save.tap()
        XCTAssertTrue(app.staticTexts["field-lesson-closed"].waitForExistence(timeout: 10), app.debugDescription)
    }

    func testLiveSignalKeepsThemesVisibleWhenSelectingAndCancelling() {
        continueAfterFailure = false
        let app = launch("live")
        let signal = app.buttons["capture-signal-observation"]
        XCTAssertTrue(signal.waitForExistence(timeout: 20), app.debugDescription)
        signal.tap()
        let priority = app.buttons["live-observation-theme-Priorité à droite"]
        XCTAssertTrue(priority.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(priority.isSelected)
        priority.tap()
        let attention = app.buttons["live-observation-status-ATTENTION"]
        XCTAssertTrue(attention.waitForExistence(timeout: 5))
        XCTAssertTrue(attention.isEnabled)
        XCTAssertTrue(priority.exists && priority.isSelected)
        XCTAssertTrue(app.buttons["live-observation-theme-Signalisation"].exists)
        XCTAssertTrue(app.buttons["live-observation-marker"].exists)
        // Cette action efface la sélection dans la même palette ; elle ne change plus de page.
        app.buttons["live-observation-back"].tap()
        XCTAssertTrue(priority.waitForExistence(timeout: 5))
        XCTAssertFalse(priority.isSelected)
        XCTAssertTrue(app.buttons["live-observation-theme-Signalisation"].exists)
        app.buttons["live-observation-close"].tap()
        XCTAssertTrue(priority.waitForNonExistence(timeout: 5))
        XCTAssertTrue(signal.isEnabled)
        signal.tap()
        XCTAssertTrue(priority.waitForExistence(timeout: 5))
        XCTAssertFalse(priority.isSelected)
        XCTAssertTrue(app.buttons["live-observation-theme-Signalisation"].exists)
        capture(app, name: "live-signal-reopened")
    }

    func testPermitReasonSurvivesCancelledDiscardAndClearsOnlyAfterAbandon() {
        continueAfterFailure = false
        let app = launch("lesson-permit")
        let confirm = completionConfirmation(in: app)
        XCTAssertTrue(confirm.waitForExistence(timeout: 20), app.debugDescription)
        confirm.tap()
        let reason = app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier == %@ AND (elementType == %lu OR elementType == %lu)",
            "lesson-permit-reason", XCUIElement.ElementType.textField.rawValue, XCUIElement.ElementType.textView.rawValue
        )).firstMatch
        XCTAssertTrue(reason.waitForExistence(timeout: 20), app.debugDescription)
        let finish = app.buttons["lesson-complete-permit"]
        XCTAssertTrue(finish.exists)
        XCTAssertFalse(finish.isEnabled)
        let text = "Permis oublié, contrôle à reprendre."
        reason.tap()
        reason.typeText(text)
        XCTAssertEqual(reason.value as? String, text)
        XCTAssertTrue(finish.isEnabled)

        let cancel = app.navigationBars["Permis d’élève"].buttons["Annuler"]
        cancel.tap()
        let discard = app.buttons["Quitter sans enregistrer"]
        XCTAssertTrue(discard.waitForExistence(timeout: 5), app.debugDescription)
        let keepEditing = app.buttons["Continuer la saisie"]
        if keepEditing.waitForExistence(timeout: 2) {
            keepEditing.tap()
        } else {
            // iOS 26 peut omettre l’action d’annulation d’un confirmationDialog
            // dans l’arbre d’accessibilité. Taper réellement hors du popover.
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.45)).tap()
        }
        XCTAssertTrue(discard.waitForNonExistence(timeout: 5))
        XCTAssertEqual(reason.value as? String, text)
        XCTAssertTrue(finish.isEnabled)
        capture(app, name: "lesson-permit-draft-preserved")

        cancel.tap()
        XCTAssertTrue(discard.waitForExistence(timeout: 5))
        discard.tap()
        XCTAssertTrue(reason.waitForNonExistence(timeout: 5))
        let reopen = app.buttons["lesson-complete"]
        XCTAssertTrue(reopen.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertFalse(app.buttons["lesson-save-report"].exists)
        reopen.tap()
        XCTAssertTrue(confirm.waitForExistence(timeout: 5), app.debugDescription)
        confirm.tap()
        XCTAssertTrue(reason.waitForExistence(timeout: 5))
        XCTAssertFalse((reason.value as? String ?? "").contains(text))
        XCTAssertFalse(finish.isEnabled)
        capture(app, name: "lesson-permit-reopened-empty")
        // Aucune commande de clôture n’est envoyée ; ce cas refuse aussi toute écriture fictive.
        app.terminate()
    }

    private func completionConfirmation(in app: XCUIApplication) -> XCUIElement {
        // Le libellé reste la référence si iOS n’expose pas l’identifiant de l’action native.
        app.buttons.matching(NSPredicate(format: "identifier == %@ OR label == %@",
            "lesson-confirm-completion", "Terminer")).firstMatch
    }

    private func waitUntilEnabled(_ element: XCUIElement, in app: XCUIApplication,
        file: StaticString = #filePath, line: UInt = #line) {
        let ready = expectation(for: NSPredicate(format: "exists == true AND enabled == true"), evaluatedWith: element)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 20), .completed, app.debugDescription, file: file, line: line)
    }

    private func nativeTab(_ title: String, in app: XCUIApplication,
        file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        // iPhone exposes a Button; iPad's _UIFloatingTabBarItemCell is a Cell, without a TabBar ancestor.
        let tab = app.descendants(matching: .any).matching(NSPredicate(
            format: "label == %@ AND (elementType == %lu OR elementType == %lu)",
            title, XCUIElement.ElementType.button.rawValue, XCUIElement.ElementType.cell.rawValue
        )).firstMatch
        XCTAssertTrue(tab.waitForExistence(timeout: 5), app.debugDescription, file: file, line: line)
        return tab
    }

    private func launch(_ screen: String, largeText: Bool = false, appearance: String? = nil) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["DRIVY_VISUAL_SCREEN"] = screen
        if largeText { app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"] }
        if let appearance { app.launchArguments += ["-drivy.appearance", appearance] }
        app.launch()
        return app
    }

    private func capture(_ app: XCUIApplication, name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
