import SwiftUI

/// Uniquement l’exception permis de R07. Les horaires sont calculés et ne demandent aucune confirmation.
struct SchoolLessonCompletionSheet: View {
    @Bindable var model: SchoolLessonReportWorkspace
    let finish: (String) async -> Bool
    /// Ce que la fiche dit d’une fin qui n’a pas abouti (trajet non enregistré, objectif vide) : lu ici aussi,
    /// sans quoi « Terminer la leçon » resterait sans réponse derrière cette feuille.
    var finishError: String? = nil
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var reason = ""
    @State private var isSubmitting = false
    @State private var confirmsDiscard = false

    private var validReason: Bool {
        !reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && reason.unicodeScalars.count <= 1_000
    }

    var body: some View {
        NavigationStack {
            Form {
                if model.mayRecordPermit {
                    Section {
                        Button {
                            isSubmitting = true
                            Task {
                                if await model.recordPermitSeen(), await finish("") { dismiss() }
                                isSubmitting = false
                            }
                        } label: {
                            // Le geste fait les deux : le contrôle du permis est enregistré pour la formation,
                            // puis la leçon est terminée. Le libellé nomme l’un et l’autre.
                            Text("Enregistrer le permis vu et terminer la leçon")
                                .font(.body.weight(.semibold))
                                .multilineTextAlignment(.leading)
                                .frame(minHeight: DrivyLayout.tapTarget)
                        }
                        .disabled(!model.canMutate || isSubmitting)
                        .accessibilityIdentifier("lesson-permit-seen")
                    }
                    .drivyFormRows()
                }
                if model.completionNeedsReason {
                    Section {
                        TextField("Situation du permis", text: $reason, axis: .vertical).lineLimit(2...6)
                            .disabled(isSubmitting)
                            .accessibilityLabel("Situation du permis")
                            .accessibilityIdentifier("lesson-permit-reason")
                        if reason.unicodeScalars.count > 1_000 {
                            DrivyActionNote(text: "Raccourcis le motif à 1 000 caractères.", isError: true)
                        }
                    } header: { Text("Permis non présenté").drivyFormSectionHeader() }
                    .drivyFormRows()
                }
            }
            .scrollContentBackground(.hidden)
            .frame(maxWidth: DrivyLayout.formColumn).frame(maxWidth: .infinity).background(DrivyTheme.canvas)
            .scrollDismissesKeyboard(.interactively)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                DrivyStickyActionBar {
                    if let message = model.errorMessage ?? finishError {
                        DrivyActionNote(text: message, isError: true)
                    } else if model.completionNeedsReason && !validReason && !isSubmitting {
                        // Une action indisponible dit pourquoi, au-dessus d’elle.
                        DrivyActionNote(text: "Indique la situation du permis.")
                    }
                    Button {
                        isSubmitting = true
                        Task {
                            if await finish(reason) { dismiss() }
                            isSubmitting = false
                        }
                    } label: {
                        HStack(spacing: DrivySpacing.xs) {
                            if isSubmitting { ProgressView().accessibilityHidden(true) }
                            Text("Terminer la leçon")
                        }
                    }
                    .buttonStyle(DrivyPrimaryButtonStyle())
                    .disabled(!model.canMutate || isSubmitting || (model.completionNeedsReason && !validReason))
                    .accessibilityIdentifier("lesson-complete-permit")
                }
            }
            .navigationTitle("Permis d’élève").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    // Une feuille qui porte une saisie se quitte par « Annuler ».
                    Button("Annuler") {
                        if reason.isEmpty { dismiss() } else { confirmsDiscard = true }
                    }.disabled(model.isBusy || isSubmitting)
                }
            }
            .alert("Quitter sans enregistrer ?", isPresented: $confirmsDiscard) {
                Button("Quitter sans enregistrer", role: .destructive) { dismiss() }
                Button("Continuer la saisie", role: .cancel) { }
            }
        }
        // Feuille courte : mi-hauteur sur iPhone, pleine hauteur aux tailles d’accessibilité.
        .presentationDetents(typeSize.isAccessibilitySize ? [.large] : [.medium, .large])
        .presentationDragIndicator(.visible)
        .interactiveDismissDisabled(!reason.isEmpty || model.isBusy || isSubmitting)
        .tint(DrivyTheme.accent)
    }
}
