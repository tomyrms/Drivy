import SwiftUI

/// Connexion dans l’app : la marque, la promesse, l’e-mail et le mot de passe, puis « Se connecter »
/// ou « J’ai un code ». Aucune page de navigateur : le mot de passe va au service de connexion de l’école.
/// L’identité et l’autorisation restent dans la racine.
struct SchoolSignInLanding: View {
    let isConfigured: Bool
    let isWorking: Bool
    let errorMessage: String?
    let signIn: (_ email: String, _ password: String) -> Void
    let joinWithCode: () -> Void
    var clearError: () -> Void = {}
    var recoveryClient: SchoolAccountRecoveryClient? = nil
    var credentialsRejected = false
    /// Bon mot de passe, compte à finaliser (#505) : « Continuer » ouvre la page de connexion de l’école.
    var accountSetupRequired = false
    var continueSetup: (_ email: String) -> Void = { _ in }
    @State private var email = ""
    @State private var password = ""
    @State private var showsRecovery = false
    @State private var checkedFields: Set<SchoolAccountFieldID> = []
    @FocusState private var focus: SchoolAccountFieldID?
    @Environment(\.dynamicTypeSize) private var typeSize

    private var canSubmit: Bool {
        isConfigured && !isWorking && SchoolSignInValidation.canSubmit(email: email, password: password)
    }

    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: DrivySpacing.xl) {
                    if !typeSize.isAccessibilitySize && proxy.size.height > 560 {
                        hero(height: min(120, proxy.size.height * 0.16))
                    }
                    Text("Tes leçons, tes trajets, ton école.")
                        .font(.drivyScreenTitle)
                        .lineSpacing(DrivySpacing.xxs)
                        .foregroundStyle(DrivyTheme.text)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                    if !isConfigured {
                        DrivyInlineMessage(text: "La connexion n’est pas activée dans cette version.", tone: .neutral)
                            .accessibilityIdentifier("school-not-configured")
                    } else {
                        form
                    }
                }
                .padding(.bottom, DrivySpacing.xl)
                .drivyPageContent(maxWidth: DrivyLayout.narrowColumn)
                .frame(minHeight: proxy.size.height)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .background(DrivyTheme.surface)
        // Un seul grand titre : la promesse. « Drivy » reste un titre de barre discret.
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if isConfigured {
                DrivyStickyActionBar(maxWidth: DrivyLayout.narrowColumn) {
                    if accountSetupRequired && !isWorking {
                        Button { focus = nil; continueSetup(email) } label: { Text("Continuer") }
                            .buttonStyle(DrivyPrimaryButtonStyle())
                            .accessibilityHint("Ouvre la page de connexion de l’école.")
                            .accessibilityIdentifier("school-sign-in-continue")
                    } else {
                        Button(action: submit) {
                            DrivyBusyLabel(title: "Se connecter", busyTitle: "Connexion…", isBusy: isWorking)
                        }
                        .buttonStyle(DrivyPrimaryButtonStyle())
                        .disabled(!canSubmit)
                        .accessibilityHint(isWorking ? "Connexion en cours." : (SchoolSignInValidation.emailIssue(email)
                            ?? SchoolSignInValidation.passwordIssue(password) ?? ""))
                        .accessibilityIdentifier("school-sign-in")
                    }
                    Button(action: joinWithCode) { Label("J’ai un code", systemImage: "number") }
                        .buttonStyle(DrivySecondaryButtonStyle())
                        .disabled(isWorking)
                        .accessibilityIdentifier("school-sign-in-with-code")
                }
            }
        }
        // Une autre saisie redemande la connexion : le refus ou l’étape à finir concernaient la précédente.
        .onChange(of: email) { _, _ in if credentialsRejected || accountSetupRequired { clearError() } }
        .onChange(of: password) { _, _ in if credentialsRejected || accountSetupRequired { clearError() } }
        .onChange(of: focus) { previous, _ in
            if let previous { checkedFields.insert(previous) }
        }
        .onChange(of: errorMessage) { _, message in
            if let message { UIAccessibility.post(notification: .announcement, argument: message) }
        }
        .sheet(isPresented: $showsRecovery) {
            if let recoveryClient { SchoolAccountRecoveryView(client: recoveryClient) }
        }
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: DrivySpacing.m) {
            if !isWorking, let errorMessage {
                if accountSetupRequired {
                    // Pas une erreur de la personne : une étape l’attend sur la page suivante.
                    DrivyInlineMessage(text: errorMessage, tone: .accent)
                        .accessibilityIdentifier("school-sign-in-setup")
                } else {
                    SchoolErrorNotice(message: errorMessage)
                        .accessibilityIdentifier("school-sign-in-error")
                }
            }
            SchoolAccountField(label: "E-mail", text: $email, kind: .email, id: .email, focus: $focus,
                               error: checkedFields.contains(.email) ? SchoolSignInValidation.emailIssue(email) : nil,
                               identifier: "school-sign-in-email", onSubmit: { focus = .password })
            SchoolAccountField(label: "Mot de passe", text: $password, kind: .currentPassword, id: .password, focus: $focus,
                               error: checkedFields.contains(.password) ? SchoolSignInValidation.passwordIssue(password) : nil,
                               identifier: "school-sign-in-password",
                               submitLabel: .go, onSubmit: submit)
            if recoveryClient != nil {
                Button("Mot de passe oublié") {
                    focus = nil; password = ""; clearError(); showsRecovery = true
                }
                .frame(minHeight: DrivyLayout.tapTarget)
                .accessibilityIdentifier("school-forgot-password")
            }
        }
        .disabled(isWorking)
    }

    private func submit() {
        guard isConfigured, !isWorking else { return }
        checkedFields.formUnion([.email, .password])
        guard canSubmit else {
            focus = SchoolSignInValidation.emailIssue(email) != nil ? .email : .password
            return
        }
        focus = nil
        signIn(email, password)
    }

    /// Transparent symbol at sign-in; the Home Screen has its own full-bleed composition.
    private func hero(height: CGFloat) -> some View {
        DrivyBrandMark()
            .frame(width: height, height: height)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
