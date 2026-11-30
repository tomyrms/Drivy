import Foundation

/// Transport réel du contrat #70. Le serveur reste désactivé en dehors du mode synthétique.
/// Aucune transformation des octets chiffrés en texte lisible n'est faite ici.
actor MessagingHTTPTransport: MessagingAPITransport {
    private let baseURL: URL
    private let sendHTTP: any SchoolHTTPTransport
    private let token: @MainActor @Sendable () async throws -> String
    private let invalidate: @MainActor @Sendable (String) async -> Bool
    private let currentScope: @MainActor @Sendable () -> MessagingScope?
    private let diagnostics: MessagingDiagnostics

    init(baseURL: URL, transport: any SchoolHTTPTransport = SchoolURLSessionTransport(),
         diagnostics: MessagingDiagnostics = .shared,
         token: @escaping @MainActor @Sendable () async throws -> String,
         invalidate: @escaping @MainActor @Sendable (String) async -> Bool,
         currentScope: @escaping @MainActor @Sendable () -> MessagingScope?) {
        self.baseURL = baseURL
        self.sendHTTP = transport
        self.token = token
        self.invalidate = invalidate
        self.currentScope = currentScope
        self.diagnostics = diagnostics
    }

    @MainActor static func using(baseURL: URL, tokenSource: any AccessTokenSource,
                                 transport: any SchoolHTTPTransport = SchoolURLSessionTransport(),
                                 currentScope: @escaping @MainActor @Sendable () -> MessagingScope?) -> MessagingHTTPTransport {
        MessagingHTTPTransport(baseURL: baseURL, transport: transport,
            token: { try await tokenSource.accessToken() },
            invalidate: { await tokenSource.invalidateAccessToken($0) }, currentScope: currentScope)
    }

    private struct Wrapper<T: Decodable>: Decodable {
        struct Context: Decodable { let schoolId: UUID; let actorPersonId: UUID; let accessEpoch: Int }
        struct MutationReceipt: Decodable { let operationId: UUID }
        let data: T
        let context: Context
        let mutationReceipt: MutationReceipt?
    }
    private struct Conversations: Decodable {
        struct Item: Decodable {
            let id: UUID; let schoolId: UUID; let kind: String; let title: String
            let lastSequence: Int; let lastReadSequence: Int; let readStateVersion: Int; let mutedUntil: String?
            // Absent ou nul : état de lecture inconnu, montré « à vérifier », pas zéro ni une liste refusée.
            let peerPersonId: UUID?; let unreadCount: Int?
        }
        let items: [Item]
        let nextCursor: UUID?
    }
    private struct Messages: Decodable {
        struct Reaction: Decodable { let emoji: String; let personIds: [UUID] }
        /// Contrat v2 : indices d'option en clair, libellés chiffrés. Index n <-> identifiant local "o(n+1)".
        struct Poll: Decodable {
            struct Vote: Decodable { let optionIndex: Int; let personIds: [UUID] }
            let optionCount: Int; let multiple: Bool; let closed: Bool; let creatorId: UUID; let votes: [Vote]
        }
        struct Media: Decodable { let mediaId: UUID; let byteSize: Int; let deleted: Bool }
        struct Item: Decodable {
            let id: UUID; let schoolId: UUID; let conversationId: UUID; let sequence: Int
            let clientMessageId: UUID; let senderId: UUID; let ciphertext: MessagingCiphertext?
            let mentionPersonIds: [UUID]; let acceptedAt: String
            let replyToMessageId: UUID?; let deletedForEveryone: Bool?; let pinned: Bool?
            let reactions: [Reaction]?; let poll: Poll?
            /// Absent ou null : message sans média. Un objet présent est validé, jamais ignoré.
            let media: Media?
        }
        struct Access: Decodable { let canWrite: Bool; let readableUntilSequence: Int?; let isGroupAdmin: Bool? }
        struct Receipt: Decodable { let personId: UUID; let lastReadSequence: Int }
        let items: [Item]
        let nextCursor: String?
        let access: Access?
        let readStates: [Receipt]?
    }
    private typealias MessageReceipt = Messages.Item
    private struct ContactList: Decodable { let contacts: [Contact]; let nextCursor: UUID? }
    private struct Contact: Decodable {
        let personId: UUID; let displayName: String; let hasPhoto: Bool?; let photoVersion: Int?; let isGroupAdmin: Bool?
    }
    private struct MemberList: Decodable { let members: [Contact]; let nextCursor: UUID? }
    private struct ConversationID: Decodable { let conversationId: UUID }
    private struct ReadState: Decodable { let lastReadSequence: Int; let mutedUntil: String?; let readStateVersion: Int }
    private struct FailureCode: Decodable { let code: String }

    func conversations(scope: MessagingScope, cursor: String?) async throws -> MessagingPageDTO<MessagingConversationDTO> {
        var query = [URLQueryItem(name: "limit", value: "50")]
        if let cursor { query.append(URLQueryItem(name: "before", value: cursor)) }
        let data: Conversations = try await request(scope: scope, method: "GET", path: ["conversations"], query: query)
        guard data.items.allSatisfy({ $0.schoolId == scope.schoolID }) else { throw MessagingFailure.invalidResponse }
        return MessagingPageDTO(items: try data.items.map { item in
            MessagingConversationDTO(id: item.id, schoolId: item.schoolId, kind: item.kind,
                title: item.title, identityDetail: nil,
                unreadCount: item.unreadCount, lastSequence: item.lastSequence,
                lastReadSequence: item.lastReadSequence, mutedUntil: try item.mutedUntil.map(date),
                readStateVersion: item.readStateVersion, peerPersonId: item.peerPersonId)
        }, nextCursor: data.nextCursor?.uuidString.lowercased())
    }

    func messages(scope: MessagingScope, conversationID: UUID, before: String?) async throws -> MessagingPageDTO<MessagingMessageDTO> {
        var query = [URLQueryItem(name: "limit", value: "50")]
        if let before { query.append(URLQueryItem(name: "cursor", value: before)) }
        let data: Messages = try await request(scope: scope, method: "GET",
            path: ["conversations", conversationID.uuidString, "messages"], query: query)
        guard data.items.allSatisfy({ $0.schoolId == scope.schoolID && $0.conversationId == conversationID }) else {
            throw MessagingFailure.invalidResponse
        }
        return MessagingPageDTO(items: try data.items.map { item in
            let meta = MessagingMessageMeta(sequence: item.sequence, replyToMessageID: item.replyToMessageId,
                deletedForEveryone: item.deletedForEveryone ?? false, pinned: item.pinned ?? false,
                reactions: (item.reactions ?? []).map { MessagingReaction(emoji: $0.emoji, personIDs: $0.personIds) },
                poll: try item.poll.map { poll in
                    guard (2...12).contains(poll.optionCount),
                          poll.votes.allSatisfy({ (0..<poll.optionCount).contains($0.optionIndex) }) else { throw MessagingFailure.invalidResponse }
                    return MessagingPollState(allowsMultiple: poll.multiple, closed: poll.closed, creatorID: poll.creatorId,
                        options: (0..<poll.optionCount).map { index in
                            .init(optionID: MessagingPollIndex.id(index),
                                  voterIDs: poll.votes.filter { $0.optionIndex == index }.flatMap(\.personIds))
                        })
                }, media: try item.media.map {
                    try MessagingMessageMediaReference(mediaID: $0.mediaId, byteSize: $0.byteSize, deleted: $0.deleted)
                })
            // Un message supprimé pour tout le monde ne garde aucune enveloppe côté client.
            return MessagingMessageDTO(id: item.id, conversationId: item.conversationId, schoolId: item.schoolId,
                senderId: item.senderId, acceptedAt: try date(item.acceptedAt),
                ciphertext: meta.deletedForEveryone ? nil : item.ciphertext, meta: meta)
        }, nextCursor: data.nextCursor,
           access: data.access.map { MessagingConversationAccess(canWrite: $0.canWrite,
               readableUntilSequence: $0.readableUntilSequence, isGroupAdmin: $0.isGroupAdmin ?? false) },
           readReceipts: (data.readStates ?? []).map { MessagingReadReceipt(personID: $0.personId, lastReadSequence: $0.lastReadSequence) })
    }

    func send(scope: MessagingScope, conversationID: UUID, body: MessagingSendDTO) async throws -> MessagingAcknowledgementDTO {
        try await sendMessage(scope: scope, conversationID: conversationID, body: body)
    }

    private func sendMessage(scope: MessagingScope, conversationID: UUID,
                             body: MessagingSendDTO) async throws -> MessagingAcknowledgementDTO {
        // Exclusivité média/sondage : refus local, avant tout jeton ou requête.
        guard body.poll == nil || body.media == nil else { throw MessagingFailure.invalidResponse }
        // Le mode média est déduit du contenu réellement émis, jamais de l'entrée appelée.
        let mediaFailures = body.media != nil
        let payload = try JSONEncoder().encode(SendBody(clientMessageId: body.clientMessageId,
            ciphertext: WireCiphertext(body.ciphertext), expectedMembersEpoch: body.ciphertext.expectedMembersEpoch,
            mentionPersonIds: body.mentionPersonIds,
            replyToMessageId: body.replyToMessageId,
            poll: body.poll.map { SendBody.Poll(optionCount: $0.optionIDs.count, multiple: $0.allowsMultiple) },
            media: body.media.map { SendBody.Media(mediaId: $0.mediaID, byteSize: $0.byteSize) }))
        // Deux bornes du protocole, mesurées sur ce qui est réellement émis et avant tout jeton ou
        // requête (#97 §4.2) : le serveur refuse `ciphertext.payload` au-delà de 12 000 caractères
        // base64, et le corps d'un message ordinaire reste sous 16 Kio.
        guard body.ciphertext.payload.base64EncodedString().utf8.count <= Self.maximumEnvelopePayloadCharacters else {
            throw MessagingFailure.invalidResponse
        }
        guard payload.count <= Self.maximumSendBodyByteCount else { throw MessagingFailure.invalidResponse }
        let receipt: MessageReceipt = try await request(scope: scope, method: "POST",
            path: ["conversations", conversationID.uuidString, "messages"], body: payload,
            mediaFailures: mediaFailures)
        guard receipt.clientMessageId == body.clientMessageId, receipt.conversationId == conversationID,
              receipt.schoolId == scope.schoolID, receipt.senderId == scope.accountID,
              receipt.ciphertext.map(WireCiphertext.init) == WireCiphertext(body.ciphertext),
              receipt.mentionPersonIds == body.mentionPersonIds else {
            throw MessagingFailure.invalidResponse
        }
        // Un objet média présent est validé tel quel ; une taille hors bornes échoue fermé.
        let mediaReference = try receipt.media.map {
            try MessagingMessageMediaReference(mediaID: $0.mediaId, byteSize: $0.byteSize, deleted: $0.deleted)
        }
        if let media = body.media {
            guard let mediaReference, mediaReference.mediaID == media.mediaID,
                  mediaReference.byteSize == media.byteSize else { throw MessagingFailure.invalidResponse }
        } else {
            // Symétrie : une intention sans média n'accepte pas un reçu qui en porte un.
            guard mediaReference == nil else { throw MessagingFailure.invalidResponse }
        }
        return MessagingAcknowledgementDTO(clientMessageId: receipt.clientMessageId, serverMessageId: receipt.id,
            conversationId: receipt.conversationId, schoolId: receipt.schoolId, acceptedAt: try date(receipt.acceptedAt),
            senderId: receipt.senderId, media: mediaReference)
    }
    private struct SendBody: Encodable {
        struct Poll: Encodable { let optionCount: Int; let multiple: Bool }
        struct Media: Encodable { let mediaId: UUID; let byteSize: Int }
        let clientMessageId: UUID
        let ciphertext: WireCiphertext
        let expectedMembersEpoch: Int?
        let mentionPersonIds: [UUID]
        let replyToMessageId: UUID?
        let poll: Poll?
        /// Optionnel : le JSON synthétisé omet la clé quand elle est nil.
        let media: Media?
    }

    /// Plafond du serveur pour `ciphertext.payload`, message comme item de signalement : 12 000
    /// caractères base64 (`apps/api/src/messaging-routes.ts`, schéma `envelope`).
    private static let maximumEnvelopePayloadCharacters = 12_000
    /// Plafond du corps JSON réellement émis pour un message ordinaire (#97 §4.2).
    private static let maximumSendBodyByteCount = 16_384
    /// Plafond du corps JSON d'un lot de signalement : 640 Kio (`bodyLimit` du serveur).
    private static let maximumReportBodyByteCount = 655_360

    /// Refus média du POST message, traduits uniquement dans le chemin média (#97 §3.12) et
    /// seulement pour les paires (statut, code) que T1 émet réellement. Aucun identifiant, aucune
    /// URL et aucun texte libre ne traversent cette traduction.
    private static func mediaFailure(status: Int, code: String) -> MessagingMediaTransportFailure? {
        switch (status, code) {
        case (400, "INVALID_MEDIA"): return .invalidIntent
        case (404, "MEDIA_NOT_FOUND"): return .notFound
        case (409, "MEDIA_INTENT_CONFLICT"): return .intentConflict
        case (409, "MEDIA_ALREADY_ATTACHED"): return .alreadyAttached
        case (409, "MEDIA_SIZE_MISMATCH"): return .sizeConflict
        case (409, "MEDIA_PURGED"): return .purged
        case (403, "MESSAGING_DEVICE_REQUIRED"): return .deviceRequired
        case (503, "MESSAGING_NOT_ENABLED"), (503, "SERVICE_UNAVAILABLE"): return .unavailable
        default: return nil
        }
    }

    /// Le contrat opaque exclut les métadonnées de file locales, y compris pour les signalements.
    private struct WireCiphertext: Encodable, Equatable {
        let scheme: String
        let keyId: String
        let payload: Data
        init(_ value: MessagingCiphertext) {
            scheme = value.scheme; keyId = value.keyID; payload = value.payload
        }
    }

    func contacts(scope: MessagingScope) async throws -> [MessagingContact] {
        var cursor: UUID?
        var contacts: [MessagingContact] = []
        repeat {
            var query = [URLQueryItem(name: "limit", value: "100")]
            if let cursor { query.append(URLQueryItem(name: "cursor", value: cursor.uuidString)) }
            let result: ContactList = try await request(scope: scope, method: "GET", path: ["contacts"], query: query)
            guard (cursor == nil || result.nextCursor != cursor), contacts.count + result.contacts.count <= 2_000 else { throw MessagingFailure.invalidResponse }
            contacts += result.contacts.map { MessagingContact(id: $0.personId, displayName: $0.displayName) }
            cursor = result.nextCursor
        } while cursor != nil
        guard Set(contacts.map(\.id)).count == contacts.count else { throw MessagingFailure.invalidResponse }
        return contacts
    }

    func generalMembers(scope: MessagingScope) async throws -> [MessagingContact] {
        var cursor: UUID?
        var members: [MessagingContact] = []
        repeat {
            var query = [URLQueryItem(name: "limit", value: "100")]
            if let cursor { query.append(URLQueryItem(name: "cursor", value: cursor.uuidString)) }
            let result: MemberList = try await request(scope: scope, method: "GET", path: ["general", "members"], query: query)
            guard (cursor == nil || result.nextCursor != cursor), members.count + result.members.count <= 2_000 else { throw MessagingFailure.invalidResponse }
            members += result.members.map { MessagingContact(id: $0.personId, displayName: $0.displayName) }
            cursor = result.nextCursor
        } while cursor != nil
        guard Set(members.map(\.id)).count == members.count else { throw MessagingFailure.invalidResponse }
        return members
    }

    func privateConversation(scope: MessagingScope, peerID: UUID) async throws -> UUID {
        let result: ConversationID = try await request(scope: scope, method: "PUT", path: ["private", peerID.uuidString])
        return result.conversationId
    }

    func generalConversation(scope: MessagingScope) async throws -> UUID {
        let result: ConversationID = try await request(scope: scope, method: "PUT", path: ["general"])
        return result.conversationId
    }

    func readState(scope: MessagingScope, conversationID: UUID, sequence: Int,
                   mutedUntil: Date?, expectedVersion: Int?) async throws -> MessagingReadState {
        guard sequence >= 0, (expectedVersion ?? 0) >= 0,
              mutedUntil == nil || expectedVersion != nil else {
            throw MessagingFailure.invalidResponse
        }
        let body = try JSONEncoder().encode(ReadBody(lastReadSequence: sequence,
            mutedUntil: mutedUntil.map { ISO8601DateFormatter().string(from: $0) }, expectedVersion: expectedVersion))
        let result: ReadState = try await request(scope: scope, method: "PUT",
            path: ["conversations", conversationID.uuidString, "read-state"], body: body)
        guard result.lastReadSequence >= sequence, result.readStateVersion >= 1 else { throw MessagingFailure.invalidResponse }
        return MessagingReadState(lastReadSequence: result.lastReadSequence,
            mutedUntil: try result.mutedUntil.map(date), version: result.readStateVersion)
    }
    private struct ReadBody: Encodable {
        let lastReadSequence: Int
        let mutedUntil: String?
        let expectedVersion: Int?

        private enum CodingKeys: String, CodingKey { case lastReadSequence, mutedUntil, expectedVersion }
        func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(lastReadSequence, forKey: .lastReadSequence)
            if let expectedVersion {
                try container.encode(expectedVersion, forKey: .expectedVersion)
                // Présent avec null = lever la sourdine. Absent = préserver la sourdine en marquant lu.
                try container.encode(mutedUntil, forKey: .mutedUntil)
            }
        }
    }

    private func date(_ text: String) throws -> Date {
        let withFraction = ISO8601DateFormatter(); withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let withoutFraction = ISO8601DateFormatter()
        guard let value = withFraction.date(from: text) ?? withoutFraction.date(from: text) else { throw MessagingFailure.invalidResponse }
        return value
    }

    private func request<T: Decodable>(scope: MessagingScope, method: String, path: [String],
                                        query: [URLQueryItem] = [], body: Data? = nil, requestID: UUID? = nil,
                                        mediaFailures: Bool = false) async throws -> T {
        guard scope.apiBaseURL == baseURL.absoluteString, await DrivyAPIClient.permits(baseURL),
              let origin = baseURL.host else { throw MessagingFailure.contextChanged }
        try await verifyCurrent(scope)
        var url = baseURL
        for part in ["v1", "schools", scope.schoolID.uuidString, "messaging"] + path { url.appendPathComponent(part) }
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { throw MessagingFailure.invalidResponse }
        components.queryItems = query.isEmpty ? nil : query
        guard let target = components.url, target.host == origin else { throw MessagingFailure.invalidResponse }
        var bearer = try await token()
        try await verifyCurrent(scope)
        for attempt in 0...1 {
            guard !bearer.isEmpty, bearer.utf8.allSatisfy({ $0 > 32 && $0 < 127 }) else { throw MessagingFailure.accessChanged }
            try await verifyCurrent(scope)
            var request = URLRequest(url: target)
            request.httpMethod = method
            request.httpBody = body
            request.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization")
            request.setValue(scope.accountID.uuidString.lowercased(), forHTTPHeaderField: "X-Drivy-Expected-Person-Id")
            request.setValue(String(scope.accessEpoch), forHTTPHeaderField: "X-Drivy-Expected-Access-Epoch")
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            request.setValue("no-store", forHTTPHeaderField: "Cache-Control")
            if let requestID { request.setValue(requestID.uuidString.lowercased(), forHTTPHeaderField: "Idempotency-Key") }
            if body != nil { request.setValue("application/json", forHTTPHeaderField: "Content-Type") }
            let response: SchoolHTTPResponse
            do { response = try await sendHTTP.send(request) }
            catch {
                if !(error is CancellationError) { diagnostics.recordIfEmpty(MessagingDiagnostics.network(path)) }
                throw error.unlessCancelled(MessagingFailure.unavailable)
            }
            try Task.checkCancellation()
            try await verifyCurrent(scope)
            guard response.url == target, response.data.count <= SchoolURLSessionTransport.maximumResponseBytes else { throw MessagingFailure.invalidResponse }
            if response.status == 401 && attempt == 0 {
                if await invalidate(bearer) { bearer = try await token(); continue }
            }
            // qa84 : sans ce code, un refus du message après chiffrement réussi restait muet sous la saisie.
            if !(200...299).contains(response.status) { diagnostics.recordIfEmpty(MessagingDiagnostics.http(path, response.status)) }
            let failureCode = (try? JSONDecoder().decode(FailureCode.self, from: response.data))?.code
            // Chemin média seulement, et seulement pour une paire (statut, code) du contrat T1 :
            // un 2xx garde le décodage du reçu, un 401/403 garde son refus d'accès, une combinaison
            // incohérente garde le refus de son statut. MESSAGING_MEMBERS_CHANGED reste ci-dessous.
            if mediaFailures, !(200...299).contains(response.status), let failureCode,
               let failure = Self.mediaFailure(status: response.status, code: failureCode) {
                throw failure
            }
            if response.status == 409 {
                if failureCode == "MESSAGING_MEMBERS_CHANGED" {
                    throw MessagingFailure.membersChanged
                }
                throw MessagingFailure.stateConflict
            }
            if response.status == 429, failureCode == "REPORT_RATE_LIMITED" {
                throw MessagingFailure.reportRateLimited
            }
            if response.status == 404 { throw MessagingFailure.conversationUnavailable }
            // Offre de l'école sans messagerie (#455) : un refus de l'usage nouveau, pas une perte d'accès. Le serveur
            // seul en décide ; un 403 sans ce code garde son sens d'accès retiré.
            if response.status == 403, failureCode == "MODULE_NOT_ENTITLED" {
                SchoolEntitlementsSignal.moduleRefused()
                throw MessagingFailure.moduleNotEntitled
            }
            if response.status == 401 || response.status == 403 { throw MessagingFailure.accessChanged }
            guard (200...299).contains(response.status) else { throw MessagingFailure.unavailable }
            guard response.contentType?.split(separator: ";").first?.trimmingCharacters(in: .whitespaces).lowercased() == "application/json" else { throw MessagingFailure.invalidResponse }
            do {
                let wrapped = try JSONDecoder().decode(Wrapper<T>.self, from: response.data)
                guard wrapped.context.schoolId == scope.schoolID,
                      wrapped.context.actorPersonId == scope.accountID,
                      wrapped.context.accessEpoch == scope.accessEpoch else { throw MessagingFailure.contextChanged }
                if let requestID {
                    guard let receipt = wrapped.mutationReceipt else { throw MessagingFailure.mutationReceiptUnavailable }
                    guard receipt.operationId == requestID else { throw MessagingFailure.invalidResponse }
                }
                return wrapped.data
            } catch let failure as MessagingFailure { throw failure }
            catch { throw MessagingFailure.invalidResponse }
        }
        throw MessagingFailure.accessChanged
    }

    // MARK: Actions v2 (docs/implementation/messaging-api-v2.md)

    /// Toute réponse `data` objet est acceptée : seul le statut et le contexte comptent.
    private struct Done: Decodable {}

    private func message(_ conversationID: UUID, _ messageID: UUID, _ tail: String...) -> [String] {
        ["conversations", conversationID.uuidString, "messages", messageID.uuidString] + tail
    }

    func mutate(scope: MessagingScope, key: MessagingMutationKey, value: MessagingMutationValue, requestID: UUID) async throws {
        let path = message(key.conversationID, key.messageID)
        switch (key.kind, value) {
        case (.reaction(let emoji), .active(let active)):
            guard MessagingReactionPalette.all.contains(emoji) else { throw MessagingFailure.invalidResponse }
            let _: Done = try await request(scope: scope, method: active ? "PUT" : "DELETE",
                path: path + ["reactions", emoji], requestID: requestID)
        case (.pin, .active(let pinned)):
            let _: Done = try await request(scope: scope, method: pinned ? "PUT" : "DELETE", path: path + ["pin"], requestID: requestID)
        case (.vote, .options(let options)):
            let _: Done = try await request(scope: scope, method: "PUT", path: path + ["poll", "votes"],
                body: try voteBody(Array(options)), requestID: requestID)
        case (.hideForMe, .active(true)), (.deleteForEveryone, .active(true)):
            let deletion: MessagingDeletionScope = key.kind == .hideForMe ? .me : .everyone
            let _: Done = try await request(scope: scope, method: "DELETE", path: path,
                query: [URLQueryItem(name: "scope", value: deletion.rawValue)], requestID: requestID)
        default: throw MessagingFailure.invalidResponse
        }
    }

    func delete(scope: MessagingScope, conversationID: UUID, messageID: UUID, for deletion: MessagingDeletionScope) async throws {
        let _: Done = try await request(scope: scope, method: "DELETE", path: message(conversationID, messageID),
                                        query: [URLQueryItem(name: "scope", value: deletion.rawValue)])
    }

    func setReaction(scope: MessagingScope, conversationID: UUID, messageID: UUID, emoji: String, active: Bool) async throws {
        guard MessagingReactionPalette.all.contains(emoji) else { throw MessagingFailure.invalidResponse }
        let _: Done = try await request(scope: scope, method: active ? "PUT" : "DELETE",
                                        path: message(conversationID, messageID, "reactions", emoji))
    }

    func setPinned(scope: MessagingScope, conversationID: UUID, messageID: UUID, pinned: Bool) async throws {
        let _: Done = try await request(scope: scope, method: pinned ? "PUT" : "DELETE", path: message(conversationID, messageID, "pin"))
    }

    func vote(scope: MessagingScope, conversationID: UUID, messageID: UUID, optionIDs: [String]) async throws {
        let _: Done = try await request(scope: scope, method: "PUT", path: message(conversationID, messageID, "poll", "votes"),
                                        body: try voteBody(optionIDs))
    }

    private func voteBody(_ optionIDs: [String]) throws -> Data {
        struct Body: Encodable { let optionIndexes: [Int] }
        let indexes = try optionIDs.map { id -> Int in
            guard let index = MessagingPollIndex.index(id) else { throw MessagingFailure.invalidResponse }
            return index
        }
        return try JSONEncoder().encode(Body(optionIndexes: indexes.sorted()))
    }

    func closePoll(scope: MessagingScope, conversationID: UUID, messageID: UUID) async throws {
        let _: Done = try await request(scope: scope, method: "POST", path: message(conversationID, messageID, "poll", "close"))
    }

    func setGroupAdmin(scope: MessagingScope, personID: UUID, admin: Bool) async throws {
        let _: Done = try await request(scope: scope, method: admin ? "PUT" : "DELETE", path: ["general", "admins", personID.uuidString])
    }

    func removeGeneralMember(scope: MessagingScope, personID: UUID) async throws {
        let _: Done = try await request(scope: scope, method: "DELETE", path: ["general", "members", personID.uuidString])
    }

    /// Idempotent : la personne ne lit que ce qui suit sa réintégration.
    func reinstateGeneralMember(scope: MessagingScope, personID: UUID) async throws {
        let _: Done = try await request(scope: scope, method: "PUT", path: ["general", "members", personID.uuidString])
    }

    func members(scope: MessagingScope) async throws -> [MessagingMember] {
        var cursor: UUID?
        var members: [MessagingMember] = []
        repeat {
            var query = [URLQueryItem(name: "limit", value: "100")]
            if let cursor { query.append(URLQueryItem(name: "cursor", value: cursor.uuidString)) }
            let result: MemberList = try await request(scope: scope, method: "GET", path: ["general", "members"], query: query)
            guard (cursor == nil || result.nextCursor != cursor), members.count + result.members.count <= 2_000 else { throw MessagingFailure.invalidResponse }
            members += result.members.map { MessagingMember(id: $0.personId, displayName: $0.displayName,
                hasPhoto: ($0.hasPhoto ?? false) || $0.photoVersion != nil, isGroupAdmin: $0.isGroupAdmin ?? false) }
            cursor = result.nextCursor
        } while cursor != nil
        guard Set(members.map(\.id)).count == members.count else { throw MessagingFailure.invalidResponse }
        return members
    }

    /// Retirés du général : 403 si l'acteur n'administre pas le groupe. Date de retrait non affichée.
    func removedMembers(scope: MessagingScope) async throws -> [MessagingMember] {
        struct Removed: Decodable { let personId: UUID; let displayName: String; let photoVersion: Int? }
        struct Page: Decodable { let members: [Removed]; let nextCursor: UUID? }
        var cursor: UUID?
        var members: [MessagingMember] = []
        repeat {
            var query = [URLQueryItem(name: "limit", value: "100")]
            if let cursor { query.append(URLQueryItem(name: "cursor", value: cursor.uuidString)) }
            let result: Page = try await request(scope: scope, method: "GET", path: ["general", "removed-members"], query: query)
            guard (cursor == nil || result.nextCursor != cursor), members.count + result.members.count <= 2_000 else { throw MessagingFailure.invalidResponse }
            members += result.members.map { MessagingMember(id: $0.personId, displayName: $0.displayName,
                hasPhoto: $0.photoVersion != nil, isGroupAdmin: false) }
            cursor = result.nextCursor
        } while cursor != nil
        guard Set(members.map(\.id)).count == members.count else { throw MessagingFailure.invalidResponse }
        return members
    }

    func report(scope: MessagingScope, conversationID: UUID, clientReportID: UUID, items: [MessagingReportItem]) async throws {
        struct Item: Encodable { let messageId: UUID; let ciphertext: WireCiphertext }
        struct Body: Encodable { let clientReportId: UUID; let conversationId: UUID; let items: [Item] }
        guard (1...50).contains(items.count) else { throw MessagingFailure.invalidResponse }
        // Le signalement garde sa propre limite de corps (640 Kio), mais **chaque** enveloppe reste
        // soumise au plafond du serveur : 12 000 caractères base64 par item, sans exception.
        guard items.allSatisfy({
            $0.ciphertext.payload.base64EncodedString().utf8.count <= Self.maximumEnvelopePayloadCharacters
        }) else { throw MessagingFailure.invalidResponse }
        let body = try JSONEncoder().encode(Body(clientReportId: clientReportID, conversationId: conversationID,
            items: items.map { Item(messageId: $0.messageID, ciphertext: WireCiphertext($0.ciphertext)) }))
        guard body.count <= Self.maximumReportBodyByteCount else { throw MessagingFailure.invalidResponse }
        let _: Done = try await request(scope: scope, method: "POST", path: ["reports"], body: body)
    }

    private struct ReportList: Decodable {
        struct Item: Decodable {
            let messageId: UUID; let ciphertext: MessagingCiphertext
            let senderPersonId: UUID?; let senderDisplayName: String?
            let sequence: Int?; let acceptedAt: String?
        }
        struct Event: Decodable {
            let actorPersonId: UUID; let actorDisplayName: String?
            let fromStatus: String; let toStatus: String; let createdAt: String
        }
        struct Report: Decodable {
            let id: UUID; let conversationId: UUID; let conversationKind: String?
            let reporterPersonId: UUID; let reporterDisplayName: String?
            let createdAt: String; let status: String; let statusUpdatedAt: String?
            let items: [Item]; let history: [Event]
        }
        let reports: [Report]; let nextCursor: UUID?; let openCount: Int
    }
    private struct ReportStatusAnswer: Decodable {
        let reportId: UUID; let status: String; let statusUpdatedAt: String?; let history: [ReportList.Event]
    }

    /// PostgreSQL écrit les microsecondes dans un objet JSON assemblé en SQL : on garde les millisecondes.
    private func reportDate(_ text: String) throws -> Date {
        if let value = try? date(text) { return value }
        guard let dot = text.firstIndex(of: "."),
              let zone = text[dot...].firstIndex(where: { $0 == "+" || $0 == "-" || $0 == "Z" }) else {
            throw MessagingFailure.invalidResponse
        }
        let fraction = String(text[text.index(after: dot)..<zone].prefix(3))
        return try date(String(text[..<dot]) + "." + fraction + String(text[zone...]))
    }

    private func reportHistory(_ events: [ReportList.Event]) throws -> [MessagingReportHistoryEvent] {
        guard events.count <= 200 else { throw MessagingFailure.invalidResponse }
        return try events.map { event in
            guard let from = MessagingReportStatus(rawValue: event.fromStatus),
                  let to = MessagingReportStatus(rawValue: event.toStatus) else { throw MessagingFailure.invalidResponse }
            return MessagingReportHistoryEvent(actorID: event.actorPersonId, actorName: event.actorDisplayName,
                                               from: from, to: to, at: try reportDate(event.createdAt))
        }
    }

    func reports(scope: MessagingScope, status: MessagingReportStatus?, before: UUID?) async throws -> MessagingReportPage {
        var query = [URLQueryItem(name: "limit", value: "50")]
        if let status { query.append(URLQueryItem(name: "status", value: status.rawValue)) }
        if let before { query.append(URLQueryItem(name: "before", value: before.uuidString.lowercased())) }
        let data: ReportList = try await request(scope: scope, method: "GET", path: ["reports"], query: query)
        guard data.reports.count <= 50, data.openCount >= 0, before == nil || data.nextCursor != before,
              Set(data.reports.map(\.id)).count == data.reports.count else { throw MessagingFailure.invalidResponse }
        let records = try data.reports.map { report -> MessagingReportRecord in
            guard let state = MessagingReportStatus(rawValue: report.status), (1...50).contains(report.items.count),
                  Set(report.items.map(\.messageId)).count == report.items.count else { throw MessagingFailure.invalidResponse }
            let items = try report.items.map { item in
                MessagingReportEnvelope(messageID: item.messageId, senderID: item.senderPersonId, senderName: item.senderDisplayName,
                    sequence: item.sequence, acceptedAt: try item.acceptedAt.map(reportDate), ciphertext: item.ciphertext)
            }
            return MessagingReportRecord(id: report.id, conversationID: report.conversationId, conversationKind: report.conversationKind,
                reporterID: report.reporterPersonId, reporterName: report.reporterDisplayName, createdAt: try reportDate(report.createdAt),
                status: state, statusUpdatedAt: try report.statusUpdatedAt.map(reportDate), items: items,
                history: try reportHistory(report.history))
        }
        return MessagingReportPage(reports: records, nextCursor: data.nextCursor, openCount: data.openCount)
    }

    func setReportStatus(scope: MessagingScope, reportID: UUID, status: MessagingReportStatus,
                         expected: MessagingReportStatus) async throws -> MessagingReportStatusChange {
        struct Body: Encodable { let status: String; let expectedStatus: String }
        let body = try JSONEncoder().encode(Body(status: status.rawValue, expectedStatus: expected.rawValue))
        let answer: ReportStatusAnswer = try await request(scope: scope, method: "PUT",
            path: ["reports", reportID.uuidString.lowercased(), "status"], body: body)
        guard answer.reportId == reportID, let state = MessagingReportStatus(rawValue: answer.status) else {
            throw MessagingFailure.invalidResponse
        }
        return MessagingReportStatusChange(reportID: reportID, status: state,
            statusUpdatedAt: try answer.statusUpdatedAt.map(reportDate), history: try reportHistory(answer.history))
    }

    private func verifyCurrent(_ scope: MessagingScope) async throws {
        guard await currentScope() == scope else { throw MessagingFailure.contextChanged }
    }
}

struct MessagingContact: Identifiable, Sendable, Hashable {
    let id: UUID
    let displayName: String
}
