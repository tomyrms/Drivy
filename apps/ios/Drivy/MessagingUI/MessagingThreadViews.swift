import SwiftUI

/// Membres du général : nom et photo uniquement (décision 2). Un appui ouvre le profil.
struct MessagingMembersView: View {
    let workspace: MessagingWorkspace
    @State private var profile: MessagingMember?
    /// Une seule confirmation à la fois : deux `confirmationDialog` sur la même vue
    /// se neutralisent (seul le dernier attaché se présente de façon fiable).
    private enum PendingAction: Identifiable {
        case remove(MessagingMember)
        case reinstate(MessagingMember)
        var id: String {
            switch self {
            case .remove(let m): "remove-\(m.id)"
            case .reinstate(let m): "reinstate-\(m.id)"
            }
        }
        var title: String {
            switch self {
            case .remove: "Retirer du général ?"
            case .reinstate: "Réintégrer dans le général ?"
            }
        }
    }
    @State private var pending: PendingAction?
    @Environment(\.dynamicTypeSize) private var typeSize
    /// Recherche par nom dans les membres déjà autorisés (#171), sans casse ni accents ; rien d’autre n’est lu.
    @State private var query = ""

    private var isAdmin: Bool { workspace.members.first { $0.id == workspace.scope.accountID }?.isGroupAdmin ?? false }
    private var trimmedQuery: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private func matches(_ member: MessagingMember) -> Bool {
        trimmedQuery.isEmpty || workspace.profileDisplayName(member.id, fallback: member.displayName).range(of: trimmedQuery, options: [.caseInsensitive, .diacriticInsensitive]) != nil
    }
    private var shownMembers: [MessagingMember] { workspace.members.filter(matches) }
    private var shownRemoved: [MessagingMember] { isAdmin ? workspace.removedMembers.filter(matches) : [] }
    /// Repères des homonymes, la fin de l’identifiant : un appui agit toujours sur la bonne personne.
    private var references: [UUID: String] {
        HomonymReference.references((workspace.members + workspace.removedMembers).map { ($0.id, workspace.profileDisplayName($0.id, fallback: $0.displayName)) })
    }
    /// La liste est lue en entier : le total est exact.
    private var countLabel: String {
        let total = workspace.members.count
        let noun = total == 1 ? "membre" : "membres"
        return trimmedQuery.isEmpty ? "\(total) \(noun)" : "\(shownMembers.count) sur \(total) \(noun)"
    }

    var body: some View {
        let homonyms = references
        List {
            if let failure = workspace.error {
                SchoolErrorNotice(message: failure.message, retry: { Task { await workspace.loadMembers() } },
                                  retryIdentifier: "messaging.members.retry")
                    .accessibilityIdentifier("messaging.members.error")
            } else if let failure = workspace.actionError {
                SchoolErrorNotice(message: failure.message)
                    .accessibilityIdentifier("messaging.members.error")
            }
            if !trimmedQuery.isEmpty && shownMembers.isEmpty && shownRemoved.isEmpty {
                DrivyEmptyState(title: "Aucun résultat", symbol: "magnifyingglass",
                    actionTitle: "Effacer la recherche", action: { query = "" })
                    .buttonStyle(.borderless)
                    .accessibilityIdentifier("messaging.members.noResult")
            }
            Section {
                ForEach(shownMembers) { member in
                    let large = typeSize.isAccessibilitySize
                    Button { profile = member } label: {
                        // Aux tailles d’accessibilité : sans avatar, l’état passe sous le nom (DESIGN, Layout).
                        HStack(spacing: DrivySpacing.s) {
                            if !large {
                                DrivyAvatar(name: workspace.profileDisplayName(member.id, fallback: member.displayName), size: 40, photo: workspace.photo(for: member.id))
                            }
                            VStack(alignment: .leading, spacing: DrivySpacing.xxs) {
                                Text(workspace.profileDisplayName(member.id, fallback: member.displayName)).foregroundStyle(DrivyTheme.text)
                                if workspace.hasPendingProfile(for: member.id) {
                                    DrivyStatusBadge(title: "Modification en attente", tone: .warning)
                                }
                                if let reference = homonyms[member.id] {
                                    Text("Réf. \(reference)").font(.caption).foregroundStyle(DrivyTheme.muted)
                                }
                                if large { memberState(member) }
                            }
                            if !large {
                                Spacer()
                                memberState(member)
                            }
                        }
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel([workspace.profileDisplayName(member.id, fallback: member.displayName), homonyms[member.id].map { "référence \($0)" },
                                         workspace.hasPendingProfile(for: member.id) ? "Modification en attente" : nil,
                                         member.isGroupAdmin ? "administrateur" : nil].compactMap { $0 }.joined(separator: ", "))
                    .accessibilityHint("Ouvre le profil")
                    .task { if member.hasPhoto { await workspace.loadPhoto(member.id) } }
                    // Raccourcis seulement : les deux commandes vivent aussi dans le profil du membre (DESIGN, Lignes).
                    .swipeActions {
                        if canManage(member) {
                            Button(Self.removeTitle, role: .destructive) { pending = .remove(member) }
                            Button(Self.adminTitle(member)) {
                                Task { await workspace.setGroupAdmin(member.id, admin: !member.isGroupAdmin) }
                            }
                        }
                    }
                    .contextMenu {
                        if canManage(member) {
                            Button(Self.adminTitle(member), systemImage: "person.badge.shield.checkmark") {
                                Task { await workspace.setGroupAdmin(member.id, admin: !member.isGroupAdmin) }
                            }
                            Button(Self.removeTitle, systemImage: "person.badge.minus", role: .destructive) { pending = .remove(member) }
                        }
                    }
                }
            } header: {
                Text(countLabel).accessibilityIdentifier("messaging.members.count")
            }
            if !shownRemoved.isEmpty {
                Section("Retirés") {
                    ForEach(shownRemoved) { member in
                        let large = typeSize.isAccessibilitySize
                        let layout = large ? AnyLayout(VStackLayout(alignment: .leading, spacing: DrivySpacing.xxs))
                                           : AnyLayout(HStackLayout(spacing: DrivySpacing.s))
                        layout {
                            if !large {
                                DrivyAvatar(name: workspace.profileDisplayName(member.id, fallback: member.displayName), size: 40, photo: workspace.photo(for: member.id))
                            }
                            Text(workspace.profileDisplayName(member.id, fallback: member.displayName)).foregroundStyle(DrivyTheme.muted)
                            if !large { Spacer() }
                            Button("Réintégrer") { pending = .reinstate(member) }
                                .frame(minHeight: DrivyLayout.tapTarget)
                                .buttonStyle(.borderless)
                                .accessibilityLabel("Réintégrer \(workspace.profileDisplayName(member.id, fallback: member.displayName))")
                                .accessibilityIdentifier("messaging.members.reinstate")
                        }
                        .accessibilityElement(children: .contain)
                        .accessibilityLabel("\(workspace.profileDisplayName(member.id, fallback: member.displayName)), retiré du général")
                        .task { if member.hasPhoto { await workspace.loadPhoto(member.id) } }
                    }
                }
            }
        }
        .navigationTitle("Membres")
        .searchable(text: $query, prompt: "Rechercher un membre")
        .accessibilityIdentifier("messaging.members")
        .task { await workspace.loadMembers() }
        .refreshable { await workspace.loadMembers() }
        .sheet(item: $profile) { member in
            MessagingMemberProfileView(workspace: workspace, member: member)
        }
        .confirmationDialog(pending?.title ?? "", isPresented: Binding(get: { pending != nil },
                                                                       set: { if !$0 { pending = nil } }),
                            titleVisibility: .visible,
                            presenting: pending) { action in
            switch action {
            case .remove(let member):
                Button("Retirer \(workspace.profileDisplayName(member.id, fallback: member.displayName))", role: .destructive) {
                    Task { await workspace.removeMember(member.id) }
                }
                .accessibilityIdentifier("messaging.members.confirmRemove")
            case .reinstate(let member):
                Button("Réintégrer \(workspace.profileDisplayName(member.id, fallback: member.displayName))") {
                    Task { await workspace.reinstateMember(member.id) }
                }
                .accessibilityIdentifier("messaging.members.confirmReinstate")
            }
        }
    }

    /// Mêmes libellés au balayage, au menu et dans le profil.
    static let removeTitle = "Retirer du général"
    static func adminTitle(_ member: MessagingMember) -> String {
        member.isGroupAdmin ? "Retirer des administrateurs" : "Nommer administrateur"
    }

    private func canManage(_ member: MessagingMember) -> Bool { isAdmin && member.id != workspace.scope.accountID }

    @ViewBuilder private func memberState(_ member: MessagingMember) -> some View {
        if workspace.isInProgress(MessagingWorkspace.memberOperation(member.id)) {
            Text("En cours").font(.caption).foregroundStyle(DrivyTheme.muted)
                .accessibilityIdentifier("messaging.members.inProgress")
        } else if member.isGroupAdmin {
            Text("Administrateur").font(.caption).foregroundStyle(DrivyTheme.muted)
        }
    }
}

/// Profil visible depuis le général : uniquement le nom et la photo (#64, décision 2). Un administrateur du groupe
/// y trouve aussi les commandes du membre, que le balayage et le menu de la ligne ne font que raccourcir.
struct MessagingMemberProfileView: View {
    let workspace: MessagingWorkspace
    let member: MessagingMember
    @Environment(\.dismiss) private var dismiss
    @State private var confirmingRemoval = false

    /// La liste relue après une commande fait foi : le rôle affiché suit le serveur, pas la ligne touchée.
    private var current: MessagingMember { workspace.members.first { $0.id == member.id } ?? member }
    private var name: String { workspace.profileDisplayName(member.id, fallback: member.displayName) }
    private var busy: Bool { workspace.isInProgress(MessagingWorkspace.memberOperation(member.id)) }
    private var canManage: Bool {
        member.id != workspace.scope.accountID
            && workspace.members.contains { $0.id == workspace.scope.accountID && $0.isGroupAdmin }
            && workspace.members.contains { $0.id == member.id }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: DrivySpacing.l) {
                    VStack(spacing: DrivySpacing.m) {
                        DrivyAvatar(name: name, size: 120, photo: workspace.photo(for: member.id))
                        Text(name).font(.drivyTitle).multilineTextAlignment(.center)
                        if workspace.hasPendingProfile(for: member.id) {
                            DrivyStatusBadge(title: "Modification en attente", tone: .warning)
                        }
                        if current.isGroupAdmin { Text("Administrateur").foregroundStyle(DrivyTheme.muted) }
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("messaging.member.profile")
                    if canManage { actions }
                }
                .padding(.top, DrivySpacing.xl)
                .padding(.horizontal, DrivySpacing.l)
                .frame(maxWidth: DrivyLayout.compactColumn)
                .frame(maxWidth: .infinity)
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Fermer") { dismiss() } }
            }
            .confirmationDialog(MessagingMembersView.removeTitle + " ?", isPresented: $confirmingRemoval,
                                titleVisibility: .visible) {
                Button("Retirer \(name)", role: .destructive) {
                    Task {
                        await workspace.removeMember(member.id)
                        // Fermer sur la liste relue, pas sur l'absence d'erreur : un échec antérieur ne retient pas la feuille.
                        if !workspace.members.contains(where: { $0.id == member.id }) { dismiss() }
                    }
                }
                .accessibilityIdentifier("messaging.member.profile.confirmRemove")
            }
        }
        .presentationDetents([.medium, .large])
    }

    private var actions: some View {
        VStack(spacing: DrivySpacing.s) {
            if let failure = workspace.actionError ?? workspace.error {
                DrivyInlineMessage(text: failure.message, tone: .danger)
                    .accessibilityIdentifier("messaging.member.profile.error")
            }
            Button {
                Task { await workspace.setGroupAdmin(member.id, admin: !current.isGroupAdmin) }
            } label: {
                DrivyBusyLabel(title: MessagingMembersView.adminTitle(current), busyTitle: "Enregistrement…", isBusy: busy)
            }
            .buttonStyle(DrivySecondaryButtonStyle())
            .accessibilityIdentifier("messaging.member.profile.admin")
            Button(role: .destructive) { confirmingRemoval = true } label: {
                Text(MessagingMembersView.removeTitle)
            }
            .buttonStyle(DrivyDangerButtonStyle())
            .accessibilityIdentifier("messaging.member.profile.remove")
        }
        .disabled(busy)
    }
}

/// Bandeau des messages épinglés : un appui fait défiler vers le message.
struct MessagingPinnedBanner: View {
    let workspace: MessagingWorkspace
    let pinned: [MessagingWireMessage]
    let onSelect: (UUID) -> Void
    @State private var selection = MessagingPinnedSelection()
    @ScaledMetric(relativeTo: .footnote) private var bannerHeight = DrivyLayout.tapTarget
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let ids = pinned.map(\.id)
        Group {
            if let selectedID = selection.current(in: ids), let current = pinned.first(where: { $0.id == selectedID }) {
                let position = (ids.firstIndex(of: current.id) ?? 0) + 1
                let summary = workspace.contents[current.id]?.summary ?? "Message épinglé"
                // Ouvrir et parcourir sont deux actions : le texte annoncé reste celui de la cible ouverte.
                HStack(spacing: 0) {
                    Button {
                        // Une mise à jour de droits ou un désépinglage peut précéder le prochain rendu SwiftUI.
                        let available = workspace.pinnedMessages(current.conversationID).map(\.id)
                        guard available.contains(current.id) else { return }
                        selection.reconcile(with: available)
                        onSelect(current.id)
                    } label: {
                        HStack(spacing: DrivySpacing.xs) {
                            Image(systemName: "pin.fill")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(DrivyTheme.accent)
                                .accessibilityHidden(true)
                            Text(summary).lineLimit(typeSize.isAccessibilitySize ? 3 : 1).font(.footnote).foregroundStyle(DrivyTheme.text)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            if pinned.count > 1 {
                                Text("\(position)/\(pinned.count)")
                                    .font(.caption2.monospacedDigit()).foregroundStyle(DrivyTheme.muted)
                            }
                        }
                        .padding(.horizontal, DrivySpacing.s)
                        .frame(minHeight: bannerHeight)
                        .contentShape(Rectangle())
                    }
                    .accessibilityLabel("Message épinglé : \(summary)")
                    .accessibilityValue(pinned.count > 1 ? "\(position) sur \(pinned.count)" : "")
                    .accessibilityHint("Affiche ce message")
                    .accessibilityIdentifier("messaging.pinned")
                    if pinned.count > 1 {
                        Button { selection.advance(in: ids) } label: {
                            Image(systemName: "chevron.down")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(DrivyTheme.accent)
                                .frame(width: DrivyLayout.tapTarget, height: bannerHeight)
                                .contentShape(Rectangle())
                        }
                        .accessibilityLabel("Message épinglé suivant")
                        .accessibilityHint("Change l’aperçu sans déplacer la conversation")
                        .accessibilityIdentifier("messaging.pinned.next")
                        .accessibilityAdjustableAction { direction in
                            switch direction {
                            case .increment: selection.advance(in: ids)
                            case .decrement: selection.advance(in: ids, backwards: true)
                            @unknown default: break
                            }
                        }
                    }
                }
                .buttonStyle(.plain)
                .background(DrivyTheme.surfaceRaised, in: Capsule())
                .overlay(Capsule().strokeBorder(DrivyTheme.border, lineWidth: 0.5))
                .frame(maxWidth: 320)
                .padding(.top, DrivySpacing.xxs)
            }
        }
        .onChange(of: ids, initial: true) { _, available in selection.reconcile(with: available) }
    }
}

/// Sondage : choix unique par défaut, multiple si le créateur l'a activé. Un appui sur son choix le retire.
struct MessagingPollCard: View {
    let workspace: MessagingWorkspace
    let message: MessagingWireMessage
    let poll: MessagingPlainContent.Poll
    let state: MessagingPollState
    let onShowVoters: () -> Void
    /// La confirmation est présentée par la conversation, pas depuis la cellule de la liste.
    let onClose: () -> Void

    private var access: MessagingConversationAccess { workspace.access(for: message.conversationID) }
    private var myVotes: Set<String> {
        Set(state.options.filter { $0.voterIDs.contains(workspace.scope.accountID) }.map(\.optionID))
    }
    private var total: Int { Set(state.options.flatMap(\.voterIDs)).count }

    var body: some View {
        VStack(alignment: .leading, spacing: DrivySpacing.xs) {
            Label(poll.question, systemImage: "chart.bar.xaxis").font(.headline)
            Text(state.closed ? "Sondage clos" : (state.allowsMultiple ? "Plusieurs choix possibles" : "Un seul choix"))
                .font(.caption).foregroundStyle(DrivyTheme.muted)
            if workspace.mutation(.vote, on: message).map({ $0.status != .confirmed }) == true {
                // Totaux provisoires : jamais présentés comme confirmés.
                Text("Vote en cours d’enregistrement").font(.caption2).foregroundStyle(DrivyTheme.textTertiary)
                    .accessibilityIdentifier("messaging.poll.pending")
            }
            ForEach(poll.options, id: \.id) { option in
                let votes = state.options.first { $0.optionID == option.id }?.voterIDs.count ?? 0
                let chosen = myVotes.contains(option.id)
                Button {
                    let next = MessagingPollRules.toggled(myVotes, option: option.id, allowsMultiple: state.allowsMultiple)
                    workspace.vote(message, optionIDs: next)
                } label: {
                    VStack(alignment: .leading, spacing: DrivySpacing.xxs) {
                        HStack {
                            Image(systemName: chosen ? (state.allowsMultiple ? "checkmark.square.fill" : "checkmark.circle.fill")
                                                     : (state.allowsMultiple ? "square" : "circle"))
                                .foregroundStyle(chosen ? DrivyTheme.accent : DrivyTheme.muted)
                            Text(option.label).foregroundStyle(DrivyTheme.text)
                            Spacer()
                            Text(votes.formatted()).foregroundStyle(DrivyTheme.muted)
                        }
                        ProgressView(value: total == 0 ? 0 : Double(votes) / Double(total))
                            .tint(chosen ? DrivyTheme.accent : DrivyTheme.rail)
                            .accessibilityHidden(true)
                    }
                    // #142 : toute la ligne est touchable, sur au moins 44 pt.
                    .frame(minHeight: DrivyLayout.tapTarget)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!MessagingPermissions.canVote(state, access: access))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(option.label), \(votes) vote\(votes > 1 ? "s" : "")")
                .accessibilityValue(chosen ? "Choisi" : "")
                .accessibilityAddTraits(chosen ? [.isButton, .isSelected] : .isButton)
                .accessibilityHint(MessagingPermissions.canVote(state, access: access) ? (chosen ? "Retire ton vote" : "Vote pour cette option") : "")
            }
            HStack {
                Button("Voir les votes", action: onShowVoters).font(.subheadline)
                    .frame(minHeight: DrivyLayout.tapTarget)
                Spacer()
                if workspace.isInProgress(MessagingWorkspace.pollCloseOperation(message.id)) {
                    Text("Clôture en cours").font(.subheadline).foregroundStyle(DrivyTheme.muted)
                        .accessibilityIdentifier("messaging.poll.closing")
                } else if MessagingPermissions.canClosePoll(state, account: workspace.scope.accountID, access: access) {
                    Button("Clore", role: .destructive, action: onClose).font(.subheadline)
                        .frame(minWidth: DrivyLayout.tapTarget, minHeight: DrivyLayout.tapTarget)
                }
            }
        }
        .accessibilityIdentifier("messaging.poll")
    }
}

/// Votants nominatifs par option, visibles des participants.
struct MessagingPollVotersSheet: View {
    struct Item: Identifiable { let poll: MessagingPollState; var id: String { poll.creatorID.uuidString + poll.options.map(\.optionID).joined() } }
    let workspace: MessagingWorkspace
    let poll: MessagingPollState
    let content: MessagingPlainContent.Poll?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List(poll.options, id: \.optionID) { option in
                Section(content?.options.first { $0.id == option.optionID }?.label ?? option.optionID) {
                    if option.voterIDs.isEmpty {
                        Text("Aucun vote").foregroundStyle(DrivyTheme.muted)
                    }
                    ForEach(option.voterIDs, id: \.self) { person in
                        HStack {
                            DrivyAvatar(name: workspace.displayName(person), size: 32, photo: workspace.photo(for: person))
                            Text(workspace.displayName(person))
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
            .navigationTitle(content?.question ?? "Votes")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Fermer") { dismiss() } }
            }
        }
    }
}

/// Création d'un sondage : question, options, choix multiple optionnel.
struct MessagingPollComposer: View {
    let onCreate: (MessagingPlainContent.Poll, Bool) async -> Bool
    @Environment(\.dismiss) private var dismiss
    @State private var question = ""
    @State private var options = ["", ""]
    @State private var multiple = false
    @State private var sending = false
    /// La mise en file a échoué : rien n’est parti et la saisie reste (#243).
    @State private var failed = false
    @State private var confirmsDiscard = false
    /// Champs déjà quittés : un manque n’y est signalé qu’après, jamais dès la première lettre (#242).
    @State private var visited: Set<Field> = []
    @FocusState private var focused: Field?

    private enum Field: Hashable {
        case question, option(Int)
        var isOption: Bool { if case .option = self { true } else { false } }
    }

    private var poll: MessagingPlainContent.Poll? { MessagingPollRules.validated(question: question, options: options) }
    private var problems: MessagingPollRules.Problems { MessagingPollRules.problems(question: question, options: options) }
    /// Une saisie existe : ni le geste ni Annuler ne la perdent sans confirmation (#243).
    private var hasInput: Bool {
        multiple || ([question] + options).contains { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    var body: some View {
        NavigationStack {
            Form {
                if failed {
                    Section {
                        DrivyFormMessage(text: "Le sondage n’a pas pu être envoyé. Ta saisie est conservée.", tone: .danger)
                    }
                }
                Section("Question") {
                    VStack(alignment: .leading, spacing: DrivySpacing.xs) {
                        TextField("Question", text: $question, axis: .vertical)
                            .focused($focused, equals: .question)
                            .accessibilityIdentifier("messaging.poll.question")
                            .accessibilityHint(questionHint ?? "")
                        if let questionHint { hint(questionHint) }
                    }
                }
                Section {
                    ForEach(options.indices, id: \.self) { index in
                        VStack(alignment: .leading, spacing: DrivySpacing.xs) {
                            TextField("Option \(index + 1)", text: $options[index])
                                .focused($focused, equals: .option(index))
                                .accessibilityIdentifier("messaging.poll.option.\(index)")
                                .accessibilityHint(optionHint(index) ?? "")
                            if let message = optionHint(index) { hint(message) }
                        }
                    }
                    .onDelete { set in if options.count - set.count >= 2 { options.remove(atOffsets: set) } }
                    if options.count < MessagingPollRules.maxOptions {
                        Button("Ajouter une option", systemImage: "plus") {
                            options.append(""); focused = .option(options.count - 1)
                        }
                    }
                } header: { Text("Options") } footer: {
                    // Rattaché à aucun champ : VoiceOver le lit tel quel.
                    if let optionsHint { DrivyFormMessage(text: optionsHint, tone: .warning) }
                }
                Section {
                    Toggle("Plusieurs choix", isOn: $multiple).accessibilityIdentifier("messaging.poll.multiple")
                }
            }
            .onChange(of: focused) { previous, _ in if let previous { visited.insert(previous) } }
            .navigationTitle("Sondage")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Annuler") { if hasInput { confirmsDiscard = true } else { dismiss() } }
                        .disabled(sending)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Envoyer") {
                        guard let poll else { return }
                        sending = true; failed = false
                        Task {
                            if await onCreate(poll, multiple) { dismiss() } else { failed = true }
                            sending = false
                        }
                    }
                    .disabled(poll == nil || sending)
                    .accessibilityIdentifier("messaging.poll.send")
                }
            }
            .confirmationDialog("Abandonner ce sondage ?", isPresented: $confirmsDiscard, titleVisibility: .visible) {
                Button("Abandonner", role: .destructive) { dismiss() }
                Button("Continuer la saisie", role: .cancel) {}
            } message: { Text("La question et les options saisies seront perdues.") }
            .onChange(of: failed) { _, value in
                if value { UIAccessibility.post(notification: .announcement, argument: "Le sondage n’a pas pu être envoyé. Ta saisie est conservée.") }
            }
        }
        .interactiveDismissDisabled(hasInput || sending)
    }

    // MARK: Explications (#242)

    private var questionHint: String? {
        if let length = problems.questionLength { return Self.tooLong(length) }
        return problems.questionMissing && visited.contains(.question) ? "Écris la question." : nil
    }

    private func optionHint(_ index: Int) -> String? {
        if let length = problems.optionLengths[index] { return Self.tooLong(length) }
        return problems.duplicates.contains(index) ? "Cette option est déjà proposée." : nil
    }

    private var optionsHint: String? {
        guard problems.tooFewOptions, visited.contains(where: \.isOption) else { return nil }
        return "Il faut au moins deux options."
    }

    private static func tooLong(_ length: Int) -> String {
        "\(length) caractères : \(MessagingPollRules.maxLength) au maximum."
    }

    /// Sous un champ : VoiceOver l’entend comme indice du champ, pas une seconde fois.
    private func hint(_ text: String) -> some View {
        DrivyFormMessage(text: text, tone: .warning).accessibilityHidden(true)
    }
}

/// Recherche locale dans l'historique déchiffré stocké sur l'appareil, limitée à cette conversation.
struct MessagingSearchView: View {
    let workspace: MessagingWorkspace
    let conversationID: UUID
    var conversationTitle: String? = nil
    let onSelect: (UUID) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var results: [MessagingHistoryEntry] = []
    /// La recherche dont `results` est la réponse : « Aucun résultat » n’est dit qu’une fois elle terminée.
    @State private var searchedQuery: String?
    /// L’historique protégé de l’appareil a pu être lu pour cette réponse (#244).
    @State private var historyAvailable = true
    @Environment(\.dynamicTypeSize) private var typeSize

    private var hasQuery: Bool { !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    /// Une frappe plus récente que la réponse : les résultats d’avant ne sont plus montrés comme les siens.
    private var isSearching: Bool { hasQuery && searchedQuery != query }

    var body: some View {
        NavigationStack {
            List {
                if hasQuery && !isSearching && !historyAvailable {
                    Section {
                        DrivyFormMessage(text: "Historique de cet appareil illisible : seuls les messages affichés ont été cherchés.",
                                         tone: .warning)
                    }
                }
                Section {
                    if isSearching {
                        HStack(spacing: DrivySpacing.s) {
                            ProgressView().accessibilityHidden(true)
                            Text("Recherche…").foregroundStyle(DrivyTheme.muted)
                        }
                        .accessibilityElement(children: .combine)
                    }
                    ForEach(isSearching ? [] : results) { entry in
                        let large = typeSize.isAccessibilitySize
                        let header = large ? AnyLayout(VStackLayout(alignment: .leading, spacing: DrivySpacing.xxs))
                                           : AnyLayout(HStackLayout())
                        Button { onSelect(entry.messageID); dismiss() } label: {
                            HStack(alignment: .top, spacing: DrivySpacing.s) {
                                if !large {
                                    DrivyAvatar(name: workspace.displayName(entry.senderID), size: 32, photo: workspace.photo(for: entry.senderID))
                                }
                                VStack(alignment: .leading, spacing: DrivySpacing.xxs) {
                                    header {
                                        Text(workspace.displayName(entry.senderID)).font(.subheadline.weight(.semibold))
                                            .foregroundStyle(DrivyTheme.text)
                                        if !large { Spacer() }
                                        Text(entry.acceptedAt, format: .dateTime.day().month().hour().minute())
                                            .font(.caption).foregroundStyle(DrivyTheme.muted)
                                    }
                                    // Le passage trouvé, pas le début du message (#245).
                                    Text(MessagingSearchExcerpt.make(entry.content, query: query))
                                        .font(.subheadline).lineLimit(large ? nil : 3).foregroundStyle(DrivyTheme.text)
                                }
                            }
                            .padding(.vertical, DrivySpacing.xxs)
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("messaging.search.result")
                    }
                    if hasQuery && !isSearching && results.isEmpty {
                        // La portée réelle : un message jamais ouvert ici n’est pas « inexistant » (#244).
                        DrivyEmptyState(title: "Aucun résultat", message: "Seuls les messages déjà ouverts sur cet appareil sont cherchés.",
                            symbol: "magnifyingglass", actionTitle: "Effacer la recherche", action: { query = "" })
                            .buttonStyle(.borderless)
                    }
                } header: {
                    Text(conversationTitle.map { "Dans « \($0) »" } ?? "Dans cette conversation")
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(DrivyTheme.canvas)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Rechercher dans cette conversation")
            .task(id: query) {
                try? await Task.sleep(for: .milliseconds(200))
                guard !Task.isCancelled else { return }
                let found = await workspace.search(query, conversationID: conversationID)
                guard !Task.isCancelled else { return }
                results = found.entries
                historyAvailable = found.historyAvailable
                searchedQuery = query
            }
            .navigationTitle("Rechercher")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Fermer") { dismiss() } }
            }
            .accessibilityIdentifier("messaging.search")
        }
    }
}
