import SwiftUI

/// Liste des discussions de l'école : onglet Messages (#98), pile sur iPhone, liste et conversation sur iPad.
struct MessagingInboxView: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var workspace: MessagingWorkspace
    @State private var connectivity = MessagingConnectivity()
    private let initialPeerID: UUID?
    @State private var route: Route?
    @State private var opening = false
    @State private var initialPeerAttempted = false
    @State private var query = ""
    @State private var filter: MessagingInboxFilter = .all
    @State private var choosesContact = false
    @State private var showsSettings = false
    /// Boîte des signalements : l'entrée n'existe que si le serveur confirme que la personne administre l'école (#77).
    @State private var reports: MessagingReportInboxModel
    @State private var showsReports = false
    /// Alerte de messagerie touchée (#74) : demande consommée ici, après relecture de la liste auprès de l'école.
    @State private var push = SchoolPushCenter.shared
    @State private var notificationFailure: String?

    fileprivate struct Route: Identifiable, Hashable {
        let id: UUID
        let title: String
        let detail: String?
        let sequence: Int
        let readSequence: Int
        let mutedUntil: Date?
        let readStateVersion: Int
        let isGeneral: Bool
    }

    private let keys: (any MessagingKeyManagement)?
    private let currentScope: @MainActor @Sendable () -> MessagingScope?
    /// L’école de cette messagerie, dite seulement à un compte de plusieurs écoles (#176) ; elle vient de la portée
    /// avec laquelle l’entrée a été composée, jamais d’un cache d’une autre école.
    private let schoolName: String?

    init(workspace: MessagingWorkspace, initialPeerID: UUID? = nil, keys: (any MessagingKeyManagement)? = nil,
         schoolName: String? = nil, currentScope: @escaping @MainActor @Sendable () -> MessagingScope?) {
        _workspace = State(initialValue: workspace)
        _reports = State(initialValue: workspace.makeReportInbox())
        self.initialPeerID = initialPeerID
        self.keys = keys
        self.schoolName = schoolName
        self.currentScope = currentScope
    }

    var body: some View {
        Group {
            if horizontalSizeClass == .regular {
                NavigationSplitView {
                    inbox
                } detail: {
                    NavigationStack {
                        if let route {
                            conversation(route).id(route.id)
                        } else {
                            ContentUnavailableView("Aucune conversation ouverte", systemImage: "bubble.left.and.bubble.right")
                        }
                    }
                }
            } else {
                NavigationStack {
                    inbox.navigationDestination(item: $route) { conversation($0) }
                }
            }
        }
        .onAppear { connectivity.start() }
        .onDisappear { connectivity.stop() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await refresh() } }
        }
        .onChange(of: connectivity.available) { _, available in
            if available { Task { await refresh() } }
        }
        .task { await initialLoad() }
        .task { await reports.probe() }
        .onChange(of: push.pendingMessagingTarget) { _, _ in Task { await openRequestedConversation() } }
    }

    // MARK: Liste

    /// L’absence est une ligne de la liste, comme dans Élèves (#140) : sous le général s’il est là, jamais par-dessus.
    @ViewBuilder private var inboxEmptyState: some View {
        Group {
            if filter == .unread && visibleConversations.isEmpty && !showsGeneralShortcut && workspace.error == nil {
                if workspace.canLoadMoreConversations {
                    DrivyEmptyState(title: "Aucun non-lu parmi les conversations chargées", symbol: "envelope.open",
                        actionTitle: "Charger d’autres conversations", action: { loadMoreConversations() })
                        .accessibilityIdentifier("messaging.unread.partial")
                } else {
                    DrivyEmptyState(title: query.isEmpty ? "Aucune conversation non lue" : "Aucun non-lu pour cette recherche",
                        symbol: "envelope.open", actionTitle: "Afficher toutes les conversations", action: { filter = .all })
                        .accessibilityIdentifier("messaging.unread.empty")
                }
            } else if searchFoundNothing {
                if workspace.canLoadMoreConversations {
                    // La recherche ne lit que les conversations chargées (#167) : jamais un « aucun résultat » définitif.
                    DrivyEmptyState(title: "Aucun résultat parmi les conversations chargées", symbol: "magnifyingglass",
                        actionTitle: "Chercher dans plus de conversations", action: { loadMoreConversations() })
                        .accessibilityIdentifier("messaging.search.partial")
                } else {
                    DrivyEmptyState(title: "Aucun résultat", symbol: "magnifyingglass",
                        actionTitle: "Effacer la recherche", action: { query = "" })
                }
            } else if filter == .all && workspace.hasLoadedConversations && query.isEmpty && privateConversations.isEmpty
                        && workspace.error == nil {
                if hasGeneral {
                    // Le général est là : il n’est pas « aucune conversation », seulement aucune conversation privée (#166).
                    DrivyEmptyState(title: "Aucune conversation privée", symbol: "person.2",
                        actionTitle: "Nouvelle conversation", action: { choosesContact = true })
                        .accessibilityIdentifier("messaging.inbox.noPrivate")
                } else {
                    DrivyEmptyState(title: "Aucune conversation", symbol: "bubble.left.and.bubble.right",
                        actionTitle: "Nouvelle conversation", action: { choosesContact = true })
                        .accessibilityIdentifier("messaging.inbox.empty")
                }
            }
        }
        .buttonStyle(.borderless)
        .listRowSeparator(.hidden)
        .drivyPlainRows()
    }

    private var searchFoundNothing: Bool { !query.isEmpty && visibleConversations.isEmpty && !showsGeneralShortcut }
    private var hasGeneral: Bool { showsGeneralShortcut || workspace.conversations.contains { $0.kind == .schoolGeneral } }

    private func loadMoreConversations() {
        Task { await workspace.loadConversations(more: true); await workspace.loadPreviews() }
    }

    private var inbox: some View {
        List {
            Picker("Conversations affichées", selection: $filter) {
                ForEach(MessagingInboxFilter.allCases) { value in Text(value.title).tag(value) }
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("messaging.inbox.filter")
            .listRowSeparator(.hidden)
            .listRowBackground(DrivyTheme.surface)
            if let error = workspace.error {
                Section {
                    SchoolErrorNotice(message: error.message, retry: { Task { await reload() } },
                                      retryIdentifier: "messaging.error.retry")
                        .accessibilityIdentifier("messaging.error")
                        .drivyClearRow()
                }
            }
            if let failure = notificationFailure {
                Section {
                    SchoolErrorNotice(message: failure)
                        .accessibilityIdentifier("messaging.notification.refused")
                        .drivyClearRow()
                }
            }
            if reports.availability == .available {
                Button { showsReports = true } label: {
                    HStack(spacing: DrivySpacing.s) {
                        Label("Signalements", systemImage: "exclamationmark.bubble")
                            .foregroundStyle(DrivyTheme.text)
                        Spacer()
                        if reports.openCount > 0 {
                            Text(reports.openCount.formatted())
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(DrivyTheme.accent)
                                .accessibilityLabel("\(reports.openCount) ouverts")
                        }
                        Image(systemName: "chevron.right")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(DrivyTheme.listChevron)
                            .accessibilityHidden(true)
                    }
                    .frame(minHeight: DrivyLayout.tapTarget)
                    // Style .plain : sans forme de toucher, seuls le texte, le nombre et la flèche répondent ; le Spacer, qui
                    // occupe le milieu de la ligne, ne répondait pas (comme MessagingInboxRow le fait déjà).
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .listRowBackground(DrivyTheme.surface)
                .accessibilityIdentifier("messaging.reports.open")
            }
            if filter == .unread {
                Section {
                    conversationRows(visibleConversations.filter { readCategory($0) == .unread })
                } header: {
                    if workspace.canLoadMoreConversations { Text("Parmi les conversations chargées") }
                }
                if showsGeneralShortcut || visibleConversations.contains(where: { readCategory($0) == .unknown }) {
                    Section("Lecture à vérifier") {
                        if showsGeneralShortcut { generalShortcut }
                        conversationRows(visibleConversations.filter { readCategory($0) == .unknown })
                    }
                }
            } else {
                if showsGeneralShortcut { generalShortcut }
                conversationRows(visibleConversations)
            }
            // En recherche aussi : la conversation cherchée peut être sur une page suivante (#167).
            if workspace.canLoadMoreConversations && !searchFoundNothing
                && !(filter == .unread && visibleConversations.isEmpty && !showsGeneralShortcut) {
                Button(query.isEmpty ? "Charger plus" : "Chercher dans plus de conversations") { loadMoreConversations() }
                    .frame(minHeight: DrivyLayout.tapTarget)
                    .disabled(workspace.loading)
                    .accessibilityIdentifier("messaging.inbox.more-conversations")
            }
            if !(workspace.loading && !workspace.hasLoadedConversations) { inboxEmptyState }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(DrivyTheme.surface.ignoresSafeArea())
        .toolbarBackground(DrivyTheme.surface, for: .navigationBar)
        .overlay {
            if workspace.loading && !workspace.hasLoadedConversations {
                ProgressView("Chargement")
            }
        }
        .navigationTitle("Messages")
        .messagingSchoolSubtitle(schoolName)
        .searchable(text: $query, prompt: "Rechercher une conversation")
        .refreshable { await reload() }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { choosesContact = true } label: {
                    Label("Nouvelle conversation", systemImage: "square.and.pencil")
                }
                .disabled(opening)
                .accessibilityIdentifier("messaging.new")
            }
            // Une seule destination : l’engrenage y mène directement, comme celui du Profil.
            ToolbarItem(placement: .topBarLeading) {
                Button { showsSettings = true } label: {
                    Label("Paramètres de Messages", systemImage: "gearshape")
                }
                .accessibilityIdentifier("messaging.settings.open")
            }
        }
        .navigationDestination(isPresented: $showsSettings) {
            MessagingSettingsView(keys: keys, scope: workspace.scope, currentScope: currentScope)
        }
        .navigationDestination(isPresented: $showsReports) {
            MessagingReportInboxView(model: reports)
        }
        .sheet(isPresented: $choosesContact) {
            MessagingContactPicker(workspace: workspace) { contact in
                choosesContact = false
                Task { await openPrivate(contact) }
            }
        }
    }

    private var generalShortcut: some View {
        Button { Task { await openGeneral() } } label: {
            MessagingInboxRow(title: "Général", preview: nil, unread: nil, muted: false,
                              photo: nil, isGeneral: true)
        }
        .buttonStyle(.plain)
        .listRowBackground(DrivyTheme.surface)
        .disabled(opening)
        .accessibilityIdentifier("messaging.general.open")
    }

    private func readCategory(_ item: MessagingConversation) -> MessagingInboxReadCategory {
        MessagingInboxReadCategory(serverUnreadCount: item.unreadCount)
    }

    private func conversationRows(_ items: [MessagingConversation]) -> some View {
        ForEach(items) { item in
            Button { open(item) } label: {
                MessagingInboxRow(title: item.kind == .schoolGeneral ? "Général" : item.title,
                    preview: workspace.preview(for: item.id), unread: item.unreadCount,
                    muted: (workspace.displayedMutedUntil(item.id, fallback: item.mutedUntil) ?? .distantPast) > Date(),
                    photo: item.peerPersonID.flatMap { workspace.photo(for: $0) }, isGeneral: item.kind == .schoolGeneral)
            }
            .task(id: item.peerPersonID) {
                if let peer = item.peerPersonID { await workspace.loadPhoto(peer) }
            }
            .buttonStyle(.plain)
            .drivyPlainRows(isSelected: route?.id == item.id && horizontalSizeClass == .regular)
            .accessibilityIdentifier(item.kind == .schoolGeneral ? "messaging.general.open" : "messaging.conversation.\(item.id)")
        }
    }

    private var privateConversations: [MessagingConversation] {
        workspace.conversations.filter { $0.kind != .schoolGeneral }
    }

    /// Le général apparaît une fois : sa ligne serveur s'il est listé, sinon un raccourci en tête.
    private var showsGeneralShortcut: Bool {
        !workspace.conversations.contains { $0.kind == .schoolGeneral } && generalMatchesQuery
    }

    private var generalMatchesQuery: Bool {
        MessagingInboxFilter.matches(query: query, title: "Général", preview: nil)
    }

    /// Le serveur trie par identifiant : la vue range par dernier message connu, puis garde l'ordre reçu.
    private var visibleConversations: [MessagingConversation] {
        let indexed = workspace.conversations.enumerated().map { (offset: $0.offset, item: $0.element,
                                                                    preview: workspace.preview(for: $0.element.id)) }
        let filtered = indexed.filter { entry in
            let title = entry.item.kind == .schoolGeneral ? "Général" : entry.item.title
            return filter.includes(serverUnreadCount: entry.item.unreadCount)
                && MessagingInboxFilter.matches(query: query, title: title, preview: entry.preview?.text)
        }
        return filtered.sorted { lhs, rhs in
            switch (lhs.preview?.date, rhs.preview?.date) {
            case let (l?, r?) where l != r: return l > r
            case (.some, nil): return true
            case (nil, .some): return false
            default: return lhs.offset < rhs.offset
            }
        }.map(\.item)
    }

    @ViewBuilder private func conversation(_ selected: Route) -> some View {
        MessagingConversationView(workspace: workspace, conversationID: selected.id,
            title: selected.title, detail: selected.detail, lastSequence: selected.sequence,
            lastReadSequence: selected.readSequence, mutedUntil: selected.mutedUntil,
            readStateVersion: selected.readStateVersion, isGeneral: selected.isGeneral)
    }

    // MARK: Chargement

    private func initialLoad() async {
        if !workspace.hasLoadedConversations { await workspace.loadConversations() }
        await workspace.loadPreviews()
        await workspace.loadContacts()
        await workspace.refreshVisible()
        if let initialPeerID, !initialPeerAttempted {
            initialPeerAttempted = true
            // Une fiche ne contourne pas le contrôle serveur. La route s'ouvre uniquement après un PUT autorisé.
            if let id = await workspace.privateConversation(peerID: initialPeerID) {
                let contact = workspace.contacts.first { $0.id == initialPeerID }
                let known = workspace.conversations.first { $0.id == id }
                route = Route(id: id, title: contact?.displayName ?? known?.title ?? "Conversation privée",
                              detail: nil, sequence: known?.lastSequence ?? 0,
                              readSequence: known?.lastReadSequence ?? 0, mutedUntil: known?.mutedUntil,
                              readStateVersion: known?.readStateVersion ?? 0, isGeneral: false)
            }
        }
        await openRequestedConversation()
    }

    /// Toucher une alerte de messagerie (#74). La charge ne porte que l'école et la conversation : les droits sont relus
    /// auprès de l'école, et seule une conversation qu'elle liste encore pour cette personne s'ouvre. Sinon, un refus clair.
    /// Rien n'est marqué lu ici : la lecture suit l'ouverture normale du fil.
    private func openRequestedConversation() async {
        guard let target = push.pendingMessagingTarget else { return }
        guard target.isFresh(at: Date()) else { _ = push.consumePendingMessagingTarget(); return }
        // Une autre école est refusée par l'accueil ; ici seule la messagerie de l'école de l'alerte la consomme.
        guard target.schoolID == workspace.scope.schoolID else { return }
        _ = push.consumePendingMessagingTarget()
        notificationFailure = nil
        opening = true; defer { opening = false }
        await workspace.loadConversations()
        var pages = 0
        while workspace.error == nil, !workspace.conversations.contains(where: { $0.id == target.conversationID }),
              workspace.canLoadMoreConversations, pages < 20 {
            await workspace.loadConversations(more: true); pages += 1
        }
        guard workspace.error == nil else { notificationFailure = "Impossible d’ouvrir la conversation pour le moment."; return }
        if let item = workspace.conversations.first(where: { $0.id == target.conversationID }) { open(item); return }
        // Le général n'est listé qu'une fois ouvert : l'école l'ouvre elle-même et ne répond que si le droit existe encore.
        if let general = await workspace.generalConversation(), general == target.conversationID { route = generalRoute(general); return }
        notificationFailure = MessagingNotificationOpening.unavailableMessage
    }

    private func reload() async {
        await workspace.loadConversations()
        await workspace.loadPreviews()
        await workspace.loadContacts()
    }

    private func refresh() async {
        await workspace.refreshVisible(conversationID: route?.id)
        await workspace.loadPreviews()
    }

    // MARK: Ouverture

    private func open(_ item: MessagingConversation) {
        route = Route(id: item.id, title: item.kind == .schoolGeneral ? "Général" : item.title,
                      detail: item.identityDetail ?? (item.kind == .schoolGeneral ? schoolName : nil),
                      sequence: item.lastSequence, readSequence: item.lastReadSequence,
                      mutedUntil: item.mutedUntil, readStateVersion: item.readStateVersion,
                      isGeneral: item.kind == .schoolGeneral)
    }

    private func openPrivate(_ contact: MessagingContact) async {
        opening = true; defer { opening = false }
        if let id = await workspace.privateConversation(peerID: contact.id) {
            let known = workspace.conversations.first { $0.id == id }
            route = Route(id: id, title: contact.displayName,
                detail: nil, sequence: known?.lastSequence ?? 0,
                readSequence: known?.lastReadSequence ?? 0, mutedUntil: known?.mutedUntil,
                readStateVersion: known?.readStateVersion ?? 0, isGeneral: false)
        }
    }

    private func openGeneral() async {
        opening = true; defer { opening = false }
        if let id = await workspace.generalConversation() { route = generalRoute(id) }
    }

    private func generalRoute(_ id: UUID) -> Route {
        let known = workspace.conversations.first { $0.id == id }
        return Route(id: id, title: "Général", detail: schoolName, sequence: known?.lastSequence ?? 0,
                     readSequence: known?.lastReadSequence ?? 0, mutedUntil: known?.mutedUntil,
                     readStateVersion: known?.readStateVersion ?? 0, isGeneral: true)
    }
}

// MARK: Cellule

private struct MessagingInboxRow: View {
    let title: String
    let preview: MessagingInboxPreview?
    let unread: Int?
    let muted: Bool
    let photo: Data?
    let isGeneral: Bool
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // Aux tailles d’accessibilité : sans avatar, date sous le nom, texte non tronqué (DESIGN, Layout).
        let large = typeSize.isAccessibilitySize
        let header = large ? AnyLayout(VStackLayout(alignment: .leading, spacing: DrivySpacing.xxs))
                           : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: DrivySpacing.xs))
        HStack(alignment: .center, spacing: DrivySpacing.m) {
            if !large { avatar }
            VStack(alignment: .leading, spacing: DrivySpacing.xxs) {
                header {
                    Text(title).font(.headline).foregroundStyle(DrivyTheme.text).lineLimit(large ? nil : 1)
                    if !large { Spacer(minLength: DrivySpacing.xs) }
                    if let date = preview?.date {
                        Text(MessagingInboxDate.compact(date))
                            .font(.caption)
                            .foregroundStyle((unread ?? 0) > 0 ? DrivyTheme.accent : DrivyTheme.muted)
                    }
                }
                HStack(alignment: .top, spacing: DrivySpacing.xs) {
                    Text(previewText)
                        .font(.subheadline)
                        .foregroundStyle(DrivyTheme.muted)
                        .lineLimit(large ? 4 : 2)
                    Spacer(minLength: DrivySpacing.xs)
                    if muted {
                        Image(systemName: "bell.slash.fill").font(.caption).foregroundStyle(DrivyTheme.muted)
                    }
                    if let unread, unread > 0 {
                        Text(unread > 99 ? "99+" : unread.formatted())
                            .font(.caption.weight(.semibold))
                            .monospacedDigit()
                            .foregroundStyle(muted ? DrivyTheme.text : DrivyTheme.onAccent)
                            .padding(.horizontal, DrivySpacing.xs)
                            .frame(minWidth: 20, minHeight: 20)
                            .background(muted ? DrivyTheme.surfaceMuted : DrivyTheme.accentFill, in: Capsule())
                    } else if unread == nil {
                        Image(systemName: "questionmark.circle")
                            .foregroundStyle(DrivyTheme.muted)
                    }
                }
            }
        }
        .padding(.vertical, DrivySpacing.xs)
        .frame(minHeight: DrivyLayout.tapTarget)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
        .accessibilityAddTraits(.isButton)
    }

    @ViewBuilder private var avatar: some View {
        if isGeneral {
            Image(systemName: "person.3.fill")
                .font(.subheadline)
                .foregroundStyle(DrivyTheme.accent)
                .frame(width: 48, height: 48)
                .background(DrivyTheme.accentSoft, in: Circle())
        } else {
            DrivyAvatar(name: title, size: 48, photo: photo)
        }
    }

    private var previewText: String {
        guard let preview, !preview.unavailable, let text = preview.text, !text.isEmpty else {
            // Raccourci du général sans aperçu : rien à annoncer.
            if isGeneral && self.preview == nil { return "" }
            return "Message chiffré"
        }
        return preview.fromMe ? "Toi : \(text)" : text
    }

    private var accessibilityText: String {
        var parts = [title]
        if let unread, unread > 0 { parts.append(unread == 1 ? "1 message non lu" : "\(unread) messages non lus") }
        else if unread == nil { parts.append("État de lecture à vérifier") }
        if !previewText.isEmpty { parts.append(previewText) }
        if let date = preview?.date { parts.append(date.formatted(.relative(presentation: .named))) }
        if muted { parts.append("en sourdine") }
        return parts.joined(separator: ", ")
    }
}

enum MessagingInboxDate {
    /// Heure aujourd'hui, « hier », jour de la semaine, puis date courte.
    static func compact(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        if calendar.isDate(date, inSameDayAs: now) {
            return date.formatted(date: .omitted, time: .shortened)
        }
        if calendar.isDateInYesterday(date) { return "Hier" }
        if let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date),
                                              to: calendar.startOfDay(for: now)).day, days < 7, days > 0 {
            return date.formatted(.dateTime.weekday(.wide))
        }
        return date.formatted(.dateTime.day(.twoDigits).month(.twoDigits).year(.twoDigits))
    }
}

// MARK: Nouvelle conversation

private struct MessagingContactPicker: View {
    let workspace: MessagingWorkspace
    let choose: (MessagingContact) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    /// Tant que la lecture n’a pas répondu, rien n’est dit des contacts : « Aucun contact » n’est jamais une attente.
    @State private var loaded = false

    private var contacts: [MessagingContact] {
        let all = workspace.contacts.sorted { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }
        guard !query.isEmpty else { return all }
        return all.filter { $0.displayName.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
    }

    var body: some View {
        NavigationStack {
            List {
                ForEach(contacts) { contact in
                    Button { choose(contact) } label: {
                        HStack(spacing: DrivySpacing.m) {
                            DrivyAvatar(name: contact.displayName, size: 40, photo: workspace.photo(for: contact.id))
                            Text(contact.displayName).foregroundStyle(DrivyTheme.text)
                            Spacer()
                        }
                        .frame(minHeight: DrivyLayout.tapTarget)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(contact.displayName)
                    .task { if workspace.photo(for: contact.id) == nil { await workspace.loadPhoto(contact.id) } }
                }
                contactsState
            }
            .listStyle(.plain)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Rechercher")
            .navigationTitle("Nouvelle conversation")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annuler") { dismiss() } }
            }
            .task { await load() }
        }
        .accessibilityIdentifier("messaging.contacts")
    }

    private func load() async {
        await workspace.loadContacts()
        loaded = true
    }

    /// Attente, panne et vraie absence se distinguent (#140) ; une panne garde « Réessayer ».
    @ViewBuilder private var contactsState: some View {
        if contacts.isEmpty {
            Group {
                if !loaded {
                    DrivyLoadingState(title: "Chargement des contacts…")
                } else if workspace.contacts.isEmpty, let error = workspace.error {
                    SchoolErrorNotice(message: error.message, retry: { loaded = false; Task { await load() } })
                } else if query.isEmpty {
                    DrivyEmptyState(title: "Aucun contact", symbol: "person.crop.circle.badge.questionmark")
                } else {
                    DrivyEmptyState(title: "Aucun résultat", symbol: "magnifyingglass",
                        actionTitle: "Effacer la recherche", action: { query = "" })
                }
            }
            .buttonStyle(.borderless)
            .listRowSeparator(.hidden)
            .drivyPlainRows()
        }
    }
}

private extension View {
    /// L’école sous le titre, seulement quand elle est utile à dire (#176).
    @ViewBuilder func messagingSchoolSubtitle(_ name: String?) -> some View {
        if let name, !name.isEmpty { navigationSubtitle(name) } else { self }
    }
}
