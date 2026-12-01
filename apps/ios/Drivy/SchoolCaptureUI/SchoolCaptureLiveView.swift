import MapKit
import SwiftUI
import UIKit

/// Displays the school session owned by the app. Leaving this view never starts
/// or stops location collection; every command is an explicit user action.
struct SchoolCaptureLiveView: View {
    @Bindable var controller: SchoolCaptureSessionController
    let learnerName: String
    var closeSaved: (() -> Void)? = nil
    var returnToLesson: (() -> Void)? = nil
    var openLesson: ((UUID, Bool) -> Void)? = nil
    var observationClient: SchoolObservationClient? = nil
    var isTabRoot: Bool = false
    /// Quitter l’écran du trajet sans toucher à la leçon ni au GPS : la collecte continue, l’app reprend ses onglets.
    var minimize: (() -> Void)? = nil
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var resetCameraID = UUID()
    /// Un trajet s’ouvre en suivi, nord en haut : la carte accompagne la voiture sans qu’on y touche.
    @State private var followMode: DrivyMapFollowMode = .position
    @State private var observationMoment: ObservationMoment?
    /// Hauteur que « Signaler » a mesurée pour ses tuiles ; gardée d’une ouverture à l’autre, elle évite un réglage visible.
    @State private var observationPaletteHeight: CGFloat?
    @State private var observationNotice: ObservationNotice?
    @State private var isFinishing = false
    @State private var confirmsFinish = false
    @State private var cancellationModel: SchoolPlanningWorkspace?
    /// L’annulation présentée, gardée pour lire son résultat à la fermeture de la feuille.
    @State private var presentedCancellation: SchoolPlanningWorkspace?
    @State private var cancellationError: String?
    @State private var isOpeningCancellation = false
    /// Passage (pause, reprise) qui dure assez pour être nommé sur sa commande ; un passage bref ne montre rien.
    @State private var slowTransition: SchoolCaptureSessionController.Transition?
    /// Origine fixe des horloges à la seconde : recalculée à chaque rendu, elle rendait les secondes irrégulières.
    @State private var clockOrigin = Date()

    /// Délai avant de nommer un passage en cours. Il retarde un indicateur, jamais un résultat.
    private static let slowTransitionDelay = Duration.milliseconds(400)

    private struct ObservationMoment: Identifiable {
        let id = UUID()
        let instant: Date
        let recorder: SchoolLiveObservationRecorder
        let anchor: SchoolLiveObservationAnchor?
    }

    private struct ObservationNotice: Identifiable {
        let receipt: SchoolLiveObservationReceipt
        let recorder: SchoolLiveObservationRecorder
        var id: UUID { receipt.id }
    }

    private enum Command { case pause, resume, retrySaving }

    private var usesInlineObservation: Bool {
        horizontalSizeClass != .regular && !dynamicTypeSize.isAccessibilitySize
    }

    private var observationPopover: Binding<ObservationMoment?> {
        Binding(get: { usesInlineObservation ? nil : observationMoment }, set: { observationMoment = $0 })
    }

    /// État dont l’écran garde la disposition : pendant une mise en pause, une reprise ou une perte de signal
    /// récupérée, celui que l’on quitte, jusqu’au résultat durable. La carte, le panneau et les commandes restent en place.
    private var shownState: SchoolCaptureSessionController.State { controller.presentedState }

    // Le corps est découpé en paliers typés : une seule chaîne de modificateurs dépassait le temps de
    // vérification de types du compilateur.
    var body: some View {
        presentations
    }

    private var screen: some View {
        Group {
            if controller.state == .idle {
                ContentUnavailableView {
                    Label("Aucun trajet en cours", systemImage: "location.slash")
                } description: {
                    Text("Ouvre une leçon pour préparer son enregistrement GPS.")
                } actions: {
                    Button("Fermer") { close() }
                        .buttonStyle(DrivySecondaryButtonStyle())
                        .fixedSize()
                }
            } else {
                GeometryReader { geometry in
                    ZStack(alignment: .bottom) {
                        Group {
                            if dynamicTypeSize.isAccessibilitySize {
                                accessibleContent(availableHeight: geometry.size.height)
                            } else if geometry.size.width >= DrivyMapLayout.sidebarBreakpoint {
                                wideContent
                            } else {
                                compactContent
                            }
                        }
                        .allowsHitTesting(!(usesInlineObservation && observationMoment != nil))
                        .accessibilityHidden(usesInlineObservation && observationMoment != nil)
                        // Pause et reprise : seuls les éléments qui en dépendent changent, par une transition courte.
                        .animation(DrivyMotion.context(reduceMotion), value: shownState == .paused)
                        if usesInlineObservation, let moment = observationMoment {
                            DrivyTheme.scrim
                                .ignoresSafeArea(edges: .top)
                                .onTapGesture { closeObservation() }
                                .accessibilityHidden(true)
                            SchoolLiveObservationPalette(recorder: moment.recorder, observedAt: moment.instant,
                                anchor: moment.anchor, onRecorded: { showObservationNotice(moment.recorder) }, onClose: closeObservation,
                                onIdealHeight: { observationPaletteHeight = $0 })
                                .frame(maxWidth: DrivyMapLayout.floatingPanelMaxWidth)
                                .frame(height: paletteHeight(for: moment.recorder, in: geometry.size))
                                .background(DrivyTheme.surfaceRaised, in: RoundedRectangle(cornerRadius: DrivyRadius.mapPanel, style: .continuous))
                                .clipShape(RoundedRectangle(cornerRadius: DrivyRadius.mapPanel, style: .continuous))
                                .drivyShadow(radius: 18, y: 8)
                                .padding(DrivySpacing.m)
                                .accessibilityAddTraits(.isModal)
                                .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                        }
                    }
                }
            }
        }
        .background(DrivyTheme.canvas)
        .foregroundStyle(DrivyTheme.text)
        .tint(DrivyTheme.accent)
        .toolbar(.hidden, for: .navigationBar)
        .interactiveDismissDisabled(isFinishing)
    }

    private var screenWithFeedback: some View {
        screen
        .sensoryFeedback(.success, trigger: observationNotice?.id) { _, newValue in newValue != nil }
        // Pause et reprise se sentent quand l’état durable change ; un arrêt en échec avertit.
        .sensoryFeedback(trigger: shownState, Self.pauseFeedback)
        .sensoryFeedback(trigger: controller.state, Self.failureFeedback)
        .alert("Terminer la leçon ?", isPresented: $confirmsFinish) {
            Button("Terminer") { finishLesson() }
                .accessibilityIdentifier("capture-confirm-finish")
            Button("Poursuivre la leçon", role: .cancel) { }
        } message: {
            if controller.state == .saved {
                Text(openLesson == nil ? "Tu pourras terminer la leçon depuis sa fiche." : SchoolLessonCompletionMessage.withoutTrip)
            } else {
                Text(openLesson == nil ? SchoolLessonCompletionMessage.stopOnly : SchoolLessonCompletionMessage.withTrip)
            }
        }
    }

    /// Pause et reprise se sentent quand l’état passe de la route à la pause, ou l’inverse ; terminer depuis la
    /// pause ne joue rien.
    nonisolated private static func pauseFeedback(_ old: SchoolCaptureSessionController.State,
                                                  _ new: SchoolCaptureSessionController.State) -> SensoryFeedback? {
        switch (old, new) {
        case (.recording, .paused), (.paused, .recording): .impact(weight: .light)
        default: nil
        }
    }

    /// Un arrêt en échec avertit.
    nonisolated private static func failureFeedback(_ old: SchoolCaptureSessionController.State,
                                                    _ new: SchoolCaptureSessionController.State) -> SensoryFeedback? {
        new == .failed ? .warning : nil
    }

    private var screenWithLifecycle: some View {
        screenWithFeedback
        .task(id: controller.captureID) {
            if let observationClient { controller.prepareLiveObservations(client: observationClient) }
        }
        .task(id: controller.transition) {
            slowTransition = nil
            guard let transition = controller.transition else { return }
            do { try await Task.sleep(for: Self.slowTransitionDelay) } catch { return }
            slowTransition = transition
        }
        .onChange(of: shownState == .paused) { _, _ in
            // La commande activée vient d’être remplacée : VoiceOver entend le résultat de la pause ou de la reprise.
            UIAccessibility.post(notification: .announcement, argument: status.title)
        }
        .onChange(of: controller.captureID) { _, _ in
            observationMoment = nil
            observationNotice = nil
            confirmsFinish = false
            resetCameraID = UUID()
            followMode = .position
        }
        .onDisappear { observationMoment = nil; observationNotice = nil }
    }

    private var presentations: some View {
        screenWithLifecycle
        .sheet(item: $cancellationModel, onDismiss: { cancellationClosed() }) { model in
            SchoolPlanningView(model: model, cancelling: true, beforeCancellation: {
                await controller.stopAndSynchronize()
            })
        }
    }

    private var compactContent: some View {
        routeMap
            .safeAreaInset(edge: .top, spacing: 0) {
                heading()
                    .frame(maxWidth: DrivyMapLayout.floatingPanelMaxWidth)
                    .padding(.horizontal, DrivySpacing.m).padding(.top, DrivySpacing.xs).padding(.bottom, DrivySpacing.xs)
                    .frame(maxWidth: .infinity)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                commandDock()
                .frame(maxWidth: DrivyMapLayout.floatingPanelMaxWidth)
                .padding(.horizontal, DrivySpacing.m).padding(.top, DrivySpacing.xs)
                // Sous le panneau, une bande de carte reste visible : la mention Apple Plans s’y lit en entier (#85).
                .padding(.bottom, showsMap ? DrivyMapLayout.attributionStrip : DrivySpacing.s)
                .frame(maxWidth: .infinity)
            }
    }

    /// Une vraie carte MapKit est à l’écran (et donc sa mention native), pas l’écran d’attente.
    private var showsMap: Bool { controller.hasDisplayedPosition || showsDevicePosition }

    private var wideContent: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: DrivySpacing.m) {
                heading(floating: false)
                // Les commandes descendent au bas de la colonne, à portée du pouce, et non collées
                // au titre ; elles défilent seulement si la colonne est trop basse.
                Spacer(minLength: 0)
                ViewThatFits(in: .vertical) {
                    wideCommands
                    ScrollView { wideCommands }
                        .scrollBounceBehavior(.basedOnSize)
                }
            }
            .padding(DrivySpacing.m)
            .frame(width: DrivyMapLayout.sidebarWidth)
            .background(DrivyTheme.canvas)
            routeMap.overlay(alignment: .bottomTrailing) {
                if controller.hasDisplayedPosition { mapControls(axis: .vertical).padding(DrivySpacing.l) }
            }
        }
    }

    private func accessibleContent(availableHeight: CGFloat) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DrivySpacing.l) {
                heading(floating: false)
                if controller.hasDisplayedPosition {
                    routeMap.frame(height: DrivyMapLayout.accessibleMapHeight)
                        .clipShape(RoundedRectangle(cornerRadius: DrivyRadius.mapPanel, style: .continuous))
                    mapControls(axis: .horizontal).frame(maxWidth: .infinity, alignment: .trailing)
                }
                if hasSessionInformation { sessionInformation }
            }
            .padding(DrivySpacing.m)
            .frame(maxWidth: DrivyMapLayout.accessibleMaxWidth)
            .frame(maxWidth: .infinity)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: DrivySpacing.s) {
                    observationNoticeView
                    actions()
                }
                    .padding(DrivySpacing.m)
                    .frame(maxWidth: DrivyMapLayout.accessibleMaxWidth)
                    .frame(maxWidth: .infinity)
            }
            .frame(maxHeight: max(160, availableHeight * 0.5))
            .background(DrivyTheme.surface)
        }
    }

    /// Trajet qui démarre sans position enregistrée encore : la carte montre déjà où se trouve l’appareil (le
    /// point de l’app Plans, jamais enregistré), comme « Aujourd’hui ». Le tracé commence à la première position
    /// enregistrée. Hors départ, sans aucune position : une attente honnête plutôt qu’une vue du pays.
    private var showsDevicePosition: Bool {
        !controller.hasDisplayedPosition && (shownState == .recording || shownState == .preparing)
    }

    @ViewBuilder private var routeMap: some View {
        if controller.hasDisplayedPosition || showsDevicePosition {
            SchoolCaptureLiveRoute(controller: controller, resetCameraID: resetCameraID,
                isRecording: shownState == .recording, showsDevicePosition: showsDevicePosition, followMode: $followMode)
        } else {
            DrivyMapPlaceholder(title: placeholderTitle, message: placeholderMessage, symbol: "location",
                isSearching: shownState == .preparing || shownState == .recording)
        }
    }

    private var placeholderTitle: String {
        switch shownState {
        case .preparing: "Préparation du GPS"
        case .recording: "En attente de position"
        case .paused: "GPS en pause"
        default: "Aucune position enregistrée"
        }
    }

    private var placeholderMessage: String {
        if let message = controller.locationMessage { return message }
        return switch shownState {
        case .preparing, .recording: "Recherche du signal GPS…"
        case .paused: "Aucune position n’est enregistrée pendant la pause."
        default: "Le GPS n’a enregistré aucune position pendant cette leçon."
        }
    }

    /// Identité et état GPS ; les actions secondaires de leçon sont dans le menu. Seule la durée est relue
    /// chaque seconde : le retour, l’état et le menu ne sont pas reconstruits à la seconde.
    @ViewBuilder private func heading(floating: Bool = true) -> some View {
        let back: DrivyMapHeaderAction? = isTabRoot ? nil : .back(label: "Revenir à la leçon",
            hint: controller.presentsStopEnabled ? "Le GPS conserve son état actuel" : "Fermer le trajet",
            isDisabled: isFinishing) { close() }
        if showsElapsed {
            DrivyLiveTopBar(context: learnerName, tickingFrom: clockOrigin, elapsed: { elapsedLabel },
                elapsedLabel: elapsedAccessibilityLabel, status: status, leading: back,
                floating: floating) { trailingCommands }
        } else {
            DrivyLiveTopBar(context: learnerName, elapsed: nil, elapsedLabel: elapsedAccessibilityLabel,
                status: status, leading: back, floating: floating) { trailingCommands }
        }
    }

    /// Sortie de l’écran à côté des trois points : elle n’arrête, ne met en pause ni ne termine rien.
    private var trailingCommands: some View {
        HStack(spacing: DrivySpacing.xs) {
            if let minimize {
                Button(action: minimize) {
                    Image(systemName: "chevron.down")
                        .font(DrivyMapGlyph.control)
                        .foregroundStyle(isFinishing ? DrivyTheme.disabledText : DrivyTheme.text)
                        .frame(width: 48, height: 48)
                        .background(DrivyTheme.surfaceMuted, in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .disabled(isFinishing)
                .accessibilityLabel("Quitter l’écran du trajet")
                .accessibilityHint(controller.state == .saved ? "Fermer le trajet" : "La leçon et le GPS continuent")
                .accessibilityIdentifier("capture-minimize")
            }
            lessonMenu
        }
    }

    private var elapsedAccessibilityLabel: String {
        controller.lessonStartedAt == nil ? "Temps écoulé depuis le départ GPS" : "Temps écoulé depuis le début de la leçon"
    }

    private var showsElapsed: Bool {
        [SchoolCaptureSessionController.State.recording, .paused, .preparing, .stopping].contains(controller.state)
    }

    /// `feedbackInPanel` : l’état d’envoi d’une observation s’insère dans le panneau (colonne, grand texte). Dans le
    /// dock posé sur la carte, il flotte au-dessus (`commandDock`) : « Signaler » ne se déplace jamais sous le doigt.
    private func commandPanel(floating: Bool = true, feedbackInPanel: Bool = true) -> some View {
        DrivyMapDock(floating: floating) {
            // Pas de bloc vide : sans information, le dock commence directement par l’action.
            if hasSessionInformation { sessionInformation }
            actions(feedbackInPanel: feedbackInPanel)
        }
    }

    /// La carte est affichée (positions enregistrées, ou position de l’appareil au départ) : le message du signal
    /// passe dans le panneau, sinon il est déjà dans l’attente qui remplace la carte.
    private var mapIsShown: Bool { controller.hasDisplayedPosition || showsDevicePosition }

    private var hasSessionInformation: Bool {
        controller.errorMessage != nil || cancellationError != nil
            || (mapIsShown && controller.locationMessage != nil)
            || (controller.transferMessage != nil && controller.finalizedSyncState == nil)
    }

    private var sessionInformation: some View {
        VStack(alignment: .leading, spacing: DrivySpacing.xs) {
            if let cancellationError { DrivyInlineMessage(text: cancellationError, tone: .warning) }
            if let error = controller.errorMessage {
                DrivyInlineMessage(text: error, tone: .warning)
            }
            if mapIsShown, let message = controller.locationMessage {
                DrivyInlineMessage(text: message, tone: .warning)
            }
            if let message = controller.transferMessage, controller.finalizedSyncState == nil {
                DrivyInlineMessage(text: message, tone: .neutral)
            }
        }
    }

    @ViewBuilder private func actions(feedbackInPanel: Bool = true) -> some View {
        if isFinishing {
            DrivyLoadingState(title: "Préparation du bilan…")
        } else {
            switch shownState {
            case .recording, .paused:
                // Un seul bloc en route et en pause : ses commandes changent, le panneau reste en place.
                collectingActions(feedbackInPanel: feedbackInPanel)
            case .preparing:
                DrivyLoadingState(title: "Préparation du GPS…")
            case .stopping:
                DrivyLoadingState(title: "Sauvegarde des positions…")
            case .saved:
                savedActions
            case .failed:
                if controller.canRetrySaving {
                    Button { run(.retrySaving) } label: {
                        Label("Réessayer la sauvegarde", systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(DrivyPrimaryButtonStyle(size: .field))
                    .accessibilityIdentifier("school-capture-retry-saving")
                }
                // La sauvegarde a échoué : la leçon se termine quand même depuis sa fiche, qui reprend l’arrêt durable
                // et dit son erreur. Sans ce bouton, il ne restait que « … » puis « Voir la leçon ».
                if let openLesson, let lessonID = controller.lessonID {
                    Button("Terminer la leçon") { openLesson(lessonID, true) }
                        .buttonStyle(DrivySecondaryButtonStyle(size: .field))
                        .accessibilityIdentifier("school-capture-failed-finish")
                }
            case .idle:
                EmptyView()
            }
        }
    }

    private func collectingActions(feedbackInPanel: Bool) -> some View {
        let paused = shownState == .paused
        return VStack(spacing: DrivySpacing.s) {
            // Une seule action principale, en grand format terrain : « Signaler » en route,
            // « Reprendre » en pause. L’autre geste garde sa place en second rang.
            // L’aplat bleu ne se fond pas : seul son libellé change d’un état à l’autre.
            if paused { resumeControls.transition(.identity) }
            else if let recorder = controller.liveObservations { signalButton(recorder, isDominant: true).transition(.identity) }
            if feedbackInPanel, let recorder = controller.liveObservations { observationFeedback(recorder) }
            // Côte à côte quand les deux libellés tiennent sur une ligne ; sinon empilés
            // (colonne iPad de 380 pt, grand texte) plutôt qu’un « Terminer / la leçon » coupé.
            if dynamicTypeSize.isAccessibilitySize {
                VStack(spacing: DrivySpacing.s) { secondaryCommands(hugsFirst: false) }
            } else {
                // En ligne, le premier geste prend sa largeur naturelle et « Terminer la leçon » le reste :
                // un partage à 50/50 coupait ce libellé même sur un grand iPhone.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: DrivySpacing.s) { secondaryCommands(hugsFirst: true) }
                    VStack(spacing: DrivySpacing.s) { secondaryCommands(hugsFirst: false) }
                }
            }
        }
    }

    /// « Signaler » : dominant en route, secondaire en pause (où « Reprendre » prend l’aplat).
    @ViewBuilder private func signalButton(_ recorder: SchoolLiveObservationRecorder, isDominant: Bool) -> some View {
        let signal = Button {
            let instant = Date()
            withAnimation(DrivyMotion.present(reduceMotion)) {
                observationMoment = ObservationMoment(instant: instant, recorder: recorder, anchor: controller.observationAnchor(at: instant))
            }
        } label: {
            Label {
                Text("Signaler")
            } icon: {
                Image("Brand-marker").resizable().scaledToFit()
                    .frame(width: 28, height: 28)
                    .accessibilityHidden(true)
            }
        }
        Group {
            if isDominant {
                signal.buttonStyle(DrivyPrimaryButtonStyle(size: .field))
            } else {
                signal.buttonStyle(DrivySecondaryButtonStyle())
            }
        }
        // Les signalements en file ne grisent pas la commande (#112) : chaque geste est conservé sur l’appareil et part
        // à la suite du précédent. Seule une autre demande de l’école ferme « Signaler ».
        .disabled(!recorder.acceptsSignal || isFinishing)
        // À l’ouverture seulement : la fermeture (enregistrée ou non) ne double pas le retour de succès.
        .sensoryFeedback(trigger: observationMoment?.id) { _, moment in moment != nil ? .impact(weight: .medium) : nil }
        .accessibilityIdentifier("capture-signal-observation")
        .popover(item: observationPopover, attachmentAnchor: .rect(.bounds)) { moment in
            SchoolLiveObservationSheet(recorder: moment.recorder, observedAt: moment.instant, anchor: moment.anchor,
                onRecorded: { showObservationNotice(moment.recorder) }, onIdealHeight: { observationPaletteHeight = $0 })
                .frame(width: horizontalSizeClass == .regular ? DrivyMapLayout.reportPopoverSize.width : nil,
                       height: horizontalSizeClass == .regular ? popoverHeight(for: moment.recorder) : nil)
                .presentationCompactAdaptation(.sheet)
        }
    }

    /// Volet posé sur la carte : la hauteur que ses tuiles demandent, sans dépasser l’écran. Peu de tuiles, volet bas ;
    /// au-delà de neuf, la hauteur des neuf premières, et la grille défile vers les suivantes.
    private func paletteHeight(for recorder: SchoolLiveObservationRecorder, in size: CGSize) -> CGFloat {
        let width = min(DrivyMapLayout.floatingPanelMaxWidth, max(0, size.width - 2 * DrivySpacing.m))
        let wanted = observationPaletteHeight ?? SchoolSignalGridLayout.estimatedPaletteHeight(
            tileCount: recorder.expectedTileCount, width: width, textSize: dynamicTypeSize)
        return min(wanted, max(0, size.height - DrivySpacing.xl))
    }

    /// Popover de l’iPad : jamais plus haut que sa taille de référence, plus bas quand il y a peu de tuiles.
    private func popoverHeight(for recorder: SchoolLiveObservationRecorder) -> CGFloat {
        let wanted = observationPaletteHeight ?? SchoolSignalGridLayout.estimatedPaletteHeight(
            tileCount: recorder.expectedTileCount, width: DrivyMapLayout.reportPopoverSize.width, textSize: dynamicTypeSize)
        return min(wanted, DrivyMapLayout.reportPopoverSize.height)
    }

    private func closeObservation() {
        withAnimation(DrivyMotion.present(reduceMotion)) { observationMoment = nil }
    }

    private func showObservationNotice(_ recorder: SchoolLiveObservationRecorder) {
        guard let receipt = recorder.lastAdded else { return }
        withAnimation(DrivyMotion.reveal(reduceMotion)) {
            observationNotice = ObservationNotice(receipt: receipt, recorder: recorder)
        }
    }

    @ViewBuilder private var observationNoticeView: some View {
        if let notice = observationNotice {
            SchoolObservationUndoBanner(recorder: notice.recorder, receipt: notice.receipt) {
                guard observationNotice?.id == notice.id else { return }
                withAnimation(DrivyMotion.reveal(reduceMotion)) { observationNotice = nil }
            }
        }
    }

    private func commandDock(floating: Bool = true) -> some View {
        let floatsFeedback = floatingFeedbackRecorder != nil
        let noticeSpacing = observationNotice == nil && !floatsFeedback ? DrivySpacing.s : DrivySpacing.xl
        return commandPanel(floating: floating, feedbackInPanel: false)
            .overlay(alignment: .top) {
                VStack(alignment: .trailing, spacing: DrivySpacing.s) {
                    if controller.hasDisplayedPosition { mapControls(axis: .horizontal) }
                    observationNoticeView
                    if let recorder = floatingFeedbackRecorder {
                        VStack(alignment: .leading, spacing: DrivySpacing.s) { observationFeedback(recorder) }
                            .padding(DrivySpacing.s)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(DrivyTheme.surfaceRaised, in: RoundedRectangle(cornerRadius: DrivyRadius.content, style: .continuous))
                            .drivyShadow(radius: 12, y: 4)
                            .transition(.opacity)
                    }
                }
                .animation(DrivyMotion.reveal(reduceMotion), value: floatsFeedback)
                .frame(maxWidth: .infinity, alignment: .trailing)
                // Le bandeau laisse aussi la ligne des mentions Apple Plans visible au bas de la carte.
                .alignmentGuide(.top) { $0[.bottom] + noticeSpacing }
            }
    }

    private var wideCommands: some View {
        VStack(spacing: DrivySpacing.s) {
            observationNoticeView
            commandPanel(floating: false)
        }
    }

    /// L’enregistreur dont l’état d’envoi s’affiche au-dessus du dock (en route ou en pause, hors fin de leçon).
    private var floatingFeedbackRecorder: SchoolLiveObservationRecorder? {
        guard !isFinishing, shownState == .recording || shownState == .paused,
              let recorder = controller.liveObservations, hasObservationFeedback(recorder) else { return nil }
        return recorder
    }

    /// Même règle que `observationFeedback` : vrai quand elle montre quelque chose.
    private func hasObservationFeedback(_ recorder: SchoolLiveObservationRecorder) -> Bool {
        if recorder.isSending { return observationNotice == nil && !recorder.isSettlingGesture }
        if recorder.pending != nil { return true }
        if recorder.errorMessage != nil { return !(observationNotice != nil && recorder.undoState == .refused) }
        return false
    }

    @ViewBuilder private func observationFeedback(_ recorder: SchoolLiveObservationRecorder) -> some View {
        if recorder.isSending {
            // L’envoi qui suit le geste est bref : seul un nouvel essai demandé nomme son attente dans le panneau.
            if observationNotice == nil, !recorder.isSettlingGesture { DrivyLoadingState(title: "Envoi de l’observation…") }
        }
        else if recorder.pending != nil {
            DrivyInlineMessage(text: recorder.errorMessage
                ?? (recorder.pendingIsForeign
                    ? "Une autre demande de l’école attend d’être vérifiée. Elle empêche de signaler pour l’instant."
                    : recorder.queuedCount > 1 ? "\(recorder.queuedCount) signalements attendent leur envoi."
                    : "Une observation attend son envoi."), tone: .warning)
            if recorder.canRetry {
                Button("Réessayer l’envoi", systemImage: "arrow.clockwise") { Task { await recorder.retry() } }
                    .buttonStyle(DrivySecondaryButtonStyle())
            } else {
                Button("Actualiser", systemImage: "arrow.clockwise") { recorder.refreshPending() }
                    .buttonStyle(DrivySecondaryButtonStyle())
            }
        } else if let error = recorder.errorMessage, !(observationNotice != nil && recorder.undoState == .refused) {
            // Un refus de l’école se lit déjà dans le bandeau du signalement : pas deux fois le même texte.
            DrivyInlineMessage(text: error, tone: .warning)
        }
    }

    /// Second rang : le geste qui n’est pas dominant (Pause en route, Signaler en pause) et « Terminer la leçon ».
    @ViewBuilder private func secondaryCommands(hugsFirst: Bool) -> some View {
        if shownState == .paused {
            if let recorder = controller.liveObservations {
                signalButton(recorder, isDominant: false)
                    .fixedSize(horizontal: hugsFirst, vertical: false)
            }
        } else {
            pauseButton
                .fixedSize(horizontal: hugsFirst, vertical: false)
        }
        Button {
            confirmsFinish = true
        } label: {
            Text("Terminer la leçon")
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
        }
        .buttonStyle(DrivySecondaryButtonStyle())
        .disabled(isFinishing || !controller.presentsStopEnabled)
        .accessibilityIdentifier("capture-finish-lesson")
    }

    /// L’apparence ne change pas pendant l’écriture de la pause ; un second appui reste sans effet,
    /// parce que `pause()` relit l’état réel.
    private var pauseButton: some View {
        let isSlow = controller.transition == .pausing && slowTransition == .pausing
        return Button {
            run(.pause)
        } label: {
            Label { Text("Pause") } icon: { commandIcon("pause.fill", isBusy: isSlow, tint: DrivyTheme.accent) }
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
        }
        .buttonStyle(DrivySecondaryButtonStyle())
        .disabled(!controller.presentsPauseEnabled)
        .accessibilityLabel("Mettre le GPS en pause")
        .accessibilityValue(isSlow ? "Mise en pause en cours" : "")
        .accessibilityIdentifier("school-capture-pause-resume")
    }

    /// La reprise est le prochain geste d’un trajet en pause : seule action principale. Elle garde son
    /// apparence pendant la relecture de l’école ; un second appui reste sans effet (`resume()` relit l’état).
    private var resumeButton: some View {
        let isSlow = controller.transition == .resuming && slowTransition == .resuming
        return Button {
            run(.resume)
        } label: {
            Label { Text("Reprendre") } icon: { commandIcon("play.fill", isBusy: isSlow, tint: DrivyTheme.onAccent) }
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
        }
        .buttonStyle(DrivyPrimaryButtonStyle(size: .field))
        .disabled(!controller.presentsResumeEnabled)
        .accessibilityLabel("Reprendre le GPS")
        .accessibilityValue(isSlow ? "Reprise en cours" : "")
        .accessibilityIdentifier("school-capture-pause-resume")
    }

    /// La reprise dépend d’une autorisation qui expire : elle seule est relue chaque seconde.
    private var resumeControls: some View {
        TimelineView(.periodic(from: clockOrigin, by: 1)) { _ in
            VStack(alignment: .leading, spacing: DrivySpacing.s) {
                resumeButton
                if !controller.presentsResumeEnabled {
                    DrivyInlineMessage(text: "La reprise du GPS n’est plus autorisée. Tu peux arrêter le GPS et poursuivre la leçon.",
                        tone: .warning)
                }
            }
        }
    }

    /// L’icône d’une commande ne devient un indicateur que si son passage dure. Cadre fixe : la rangée ne se
    /// redimensionne pas quand le symbole devient un indicateur.
    private func commandIcon(_ symbol: String, isBusy: Bool, tint: Color) -> some View {
        Group { if isBusy { ProgressView().tint(tint) } else { Image(systemName: symbol) } }
            .frame(width: 24, height: 24)
    }

    private var savedActions: some View {
        VStack(alignment: .leading, spacing: DrivySpacing.s) {
            if controller.isTransferring { DrivyLoadingState(title: "Enregistrement du trajet…") }
            if controller.synchronizationNeedsRetry {
                Button("Réessayer l’envoi du trajet", systemImage: "arrow.clockwise") {
                    Task { await controller.retrySynchronization() }
                }.buttonStyle(DrivySecondaryButtonStyle())
            }
            if let state = controller.finalizedSyncState { finalizationResult(state) }
            if controller.completedLessonID != nil && controller.completedLessonID == controller.lessonID {
                Button("Fermer le trajet") { controller.closeSaved() }
                    .buttonStyle(DrivyPrimaryButtonStyle(size: .field))
                    .accessibilityIdentifier("capture-close-completed")
            } else {
                Button("Terminer la leçon") { confirmsFinish = true }
                    .buttonStyle(DrivyPrimaryButtonStyle(size: .field)).disabled(isFinishing)
            }
        }
    }

    private var lessonMenu: some View {
        Menu {
            Button("Voir la leçon", systemImage: "doc.text") { close() }
            // #61 : une leçon commencée s’annule ; le GPS s’arrête d’abord (`beforeCancellation`), la leçon devient « Annulée ».
            if controller.completedLessonID != controller.lessonID, observationClient != nil {
                Button("Annuler la leçon", systemImage: "xmark.circle", role: .destructive) { openCancellation() }
                    .disabled(isOpeningCancellation)
                    .accessibilityIdentifier("capture-cancel-lesson")
            }
        } label: {
            // La lecture de la leçon à annuler se signale là où le geste a eu lieu : le panneau reste en place.
            Group {
                if isOpeningCancellation {
                    ProgressView()
                } else {
                    Image(systemName: "ellipsis")
                        .font(DrivyMapGlyph.control)
                        .foregroundStyle(DrivyTheme.text)
                }
            }
            .frame(width: 48, height: 48)
            .background(DrivyTheme.surfaceMuted, in: Circle())
            .contentShape(Circle())
        }
        .disabled(isFinishing)
        .accessibilityLabel("Plus d’actions")
        .accessibilityValue(isOpeningCancellation ? "Ouverture de l’annulation" : "")
        .accessibilityIdentifier("capture-more")
    }

    /// Feuille d’annulation refermée : leçon annulée par l’école, le trajet se ferme et la leçon s’ouvre.
    private func cancellationClosed() {
        guard let model = presentedCancellation else { return }
        presentedCancellation = nil
        guard let id = model.confirmedCancellationLessonID, id == model.originalLesson?.id, id == controller.lessonID else { return }
        controller.closeSaved()
        openLesson?(id, false)
    }

    private func openCancellation() {
        guard !isFinishing, !isOpeningCancellation, let client = observationClient?.agenda.planningClient else { return }
        isOpeningCancellation = true; cancellationError = nil
        Task { @MainActor in
            defer { isOpeningCancellation = false }
            do {
                let model = try await controller.cancellationWorkspace(client: client)
                // Un geste engagé pendant la lecture (fin de leçon, signalement) garde la main :
                // l’annulation ne s’ouvre pas par-dessus.
                guard !isFinishing, !confirmsFinish, observationMoment == nil else { return }
                presentedCancellation = model
                cancellationModel = model
            }
            catch { cancellationError = (error as? LocalizedError)?.errorDescription ?? "Impossible d’ouvrir l’annulation. Vérifie la connexion et réessaie." }
        }
    }

    private func finishLesson() {
        guard !isFinishing, let lessonID = controller.lessonID, let captureID = controller.captureID,
              controller.presentsStopEnabled || controller.state == .saved else { return }
        // « Terminer » arrête le GPS à l’instant, sur l’appareil et sans réseau : la borne d’arrêt est prise ici, rien
        // n’est enregistré après. La fiche s’ouvre aussitôt sur sa seule attente ; sa fin de leçon reprend la même
        // tâche d’arrêt durable avant de demander la fin à l’école. Plus de « Préparation du bilan… » ici.
        if let openLesson {
            let controller = controller
            Task { _ = await controller.stopAndSynchronize() }
            openLesson(lessonID, true)
            return
        }
        isFinishing = true
        Task { @MainActor in
            let saved = await controller.stopAndSynchronize()
            isFinishing = false
            guard saved, controller.captureID == captureID, controller.lessonID == lessonID else { return }
            if let openLesson { openLesson(lessonID, true) }
            else { close() }
        }
    }

    @ViewBuilder private func finalizationResult(_ state: SchoolCaptureSession.SyncState) -> some View {
        switch state {
        case .synced:
            resultLabel("Trajet synchronisé", symbol: "checkmark.circle.fill", tone: .accent,
                message: nil)
        case .partial:
            resultLabel("Trajet partiel", symbol: "exclamationmark.circle.fill", tone: .warning,
                message: "Le trajet est conservé avec des lacunes.")
        case .rejected:
            resultLabel("Trajet refusé par l’école", symbol: "exclamationmark.triangle.fill", tone: .warning, message: nil)
        case .uploading:
            resultLabel("Envoi encore en cours", symbol: "clock", tone: .accent,
                message: "Les positions restent conservées sur cet appareil jusqu’à la confirmation de l’école.")
        case .localOnly:
            resultLabel("Trajet conservé sur cet appareil", symbol: "iphone", tone: .neutral, message: nil)
        }
    }

    private func resultLabel(_ title: String, symbol: String, tone: DrivyTone, message: String?) -> some View {
        VStack(alignment: .leading, spacing: DrivySpacing.xxs) {
            Label {
                Text(title).foregroundStyle(tone == .neutral ? DrivyTheme.text : tone.foreground)
            } icon: {
                Image(systemName: symbol).foregroundStyle(tone == .neutral ? DrivyTheme.text : tone.signal)
            }
            .font(.headline)
            if let message {
                Text(message).font(.subheadline).foregroundStyle(DrivyTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func mapControls(axis: Axis) -> some View {
        // Vue d’ensemble seulement quand un tracé existe : une position seule n’a pas d’ensemble à montrer.
        DrivyMapControls(followMode: $followMode,
            canShowWholeRoute: controller.segments.contains { $0.measurementCount > 1 } || !controller.priorSegments.isEmpty,
            axis: axis) {
            followMode = .free
            resetCameraID = UUID()
        }
    }

    /// Same state vocabulary as the personal journey (« GPS actif », « En attente de position »).
    private var status: DrivyMapStatus {
        switch shownState {
        case .idle: DrivyMapStatus(title: "Aucun trajet en cours", symbol: "location.slash")
        case .preparing: DrivyMapStatus(title: "Préparation du GPS", symbol: "clock")
        case .recording:
            !controller.hasDisplayedPosition
                ? DrivyMapStatus(title: "En attente de position", symbol: "location")
                : DrivyMapStatus(title: "GPS actif", symbol: "location.fill", tone: .accent)
        case .paused: DrivyMapStatus(title: "GPS en pause", symbol: "pause.circle")
        case .stopping: DrivyMapStatus(title: "Sauvegarde en cours", symbol: "clock")
        case .saved: DrivyMapStatus(title: "GPS arrêté · trajet conservé", symbol: "location.slash")
        case .failed: DrivyMapStatus(title: "GPS arrêté · sauvegarde à vérifier", symbol: "exclamationmark.triangle", tone: .warning)
        }
    }

    /// Durée de la leçon depuis son départ durable : après une relance, elle reprend là où elle en est.
    /// Sans départ connu, durée d’enregistrement GPS de ce trajet.
    private var elapsedLabel: String {
        SchoolLessonElapsed.label(controller.lessonElapsedSeconds ?? controller.elapsedSeconds)
    }

    private func close() {
        guard !isFinishing else { return }
        if let lessonID = controller.lessonID, let openLesson { openLesson(lessonID, false); return }
        if controller.state == .saved { closeSaved?() }
        if let returnToLesson { returnToLesson() }
        else { dismiss() }
    }

    private func run(_ command: Command, captureID: UUID? = nil) {
        guard let id = captureID ?? controller.captureID else { return }
        Task { @MainActor in
            guard controller.captureID == id else { return }
            switch command {
            case .pause: await controller.pause()
            case .resume: await controller.resume()
            case .retrySaving: await controller.retrySaving()
            }
        }
    }
}

/// Seule cette vue lit les segments : une nouvelle position redessine la carte, pas l’écran de leçon.
private struct SchoolCaptureLiveRoute: View {
    let controller: SchoolCaptureSessionController
    let resetCameraID: UUID
    let isRecording: Bool
    let showsDevicePosition: Bool
    @Binding var followMode: DrivyMapFollowMode

    var body: some View {
        SchoolCaptureLiveMap(segments: controller.segments,
            observations: controller.liveObservations?.mapObservations ?? [],
            priorSegments: controller.priorSegments, priorObservations: controller.priorObservations,
            resetCameraID: resetCameraID, isRecording: isRecording,
            showsDevicePosition: showsDevicePosition, roadMatch: controller.liveMatch.result,
            roadRoutes: controller.liveMatch.roadRoutes, followMode: $followMode)
    }
}
