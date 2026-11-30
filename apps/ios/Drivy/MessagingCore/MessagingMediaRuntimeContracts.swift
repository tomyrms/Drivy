import Foundation

/// Intention média encore locale, telle que l'interface native la présente (#97).
///
/// Cette valeur ne porte ni clé, ni IV, ni hash, ni octets : seulement de quoi
/// afficher et piloter le geste. Le `clientMessageID` est l'identifiant stable
/// du geste ; `mediaID` l'identifiant du sceau déjà persisté.
struct MessagingMediaPendingSnapshot: Sendable, Identifiable {
    let clientMessageID: UUID
    let mediaID: UUID
    let conversationID: UUID
    let caption: String?
    let name: String
    let mime: MessagingMediaAttachment.MIME
    let byteSize: Int
    let createdAt: Date

    var id: UUID { clientMessageID }
}

/// Refus visibles du parcours média (#97). Catégories fermées, sans texte libre,
/// sans identifiant, sans nom, sans clé et sans contenu. Le mapping de
/// présentation appartient au lot UI.
enum MessagingMediaRuntimeFailure: Error, Sendable, Equatable {
    case unavailable, contextChanged, accessChanged, protectionUnavailable
    case invalidContent, invalidSize, invalidFormat, unreadable, lockedPDF
    case integrity, removed, membersChanged, alreadyInFlight, resultUnknown
    /// L'offre de l'école n'inclut pas la messagerie (#455) : la pièce n'est pas envoyée, la conversation reste lisible.
    case moduleNotEntitled
}

/// Résultat d'une tentative d'envoi média.
///
/// `cleanupPending` vrai signifie que le serveur a confirmé l'attache mais que
/// l'effacement local de l'intention n'a pas pu être prouvé : le succès serveur
/// reste acquitté, il n'est pas transformé en faux échec.
enum MessagingMediaDelivery: Sendable {
    case confirmed(MessagingAcknowledgement, cleanupPending: Bool)
    case pending(MessagingMediaRuntimeFailure)
}

/// Surface gelée du parcours média (#97), consommée par l'interface native.
///
/// Toutes les méthodes sont asynchrones ; aucune valeur de suivi ne transporte
/// d'objet UIKit/PDFKit ni de clé. Aucune erreur brute ne traverse : les
/// implémentations ramènent leurs refus aux catégories ci-dessus
/// (`CancellationError` peut rester distincte).
protocol MessagingMediaRuntime: Sendable {
    func prepare(_ data: Data, suggestedName: String) async throws -> MessagingPreparedMedia
    func enqueue(_ prepared: MessagingPreparedMedia, clientMessageID: UUID,
                 conversationID: UUID, caption: String?, mentionPersonIDs: [UUID],
                 replyToMessageID: UUID?) async throws -> MessagingMediaPendingSnapshot
    func pending(conversationID: UUID) async throws -> [MessagingMediaPendingSnapshot]
    func send(clientMessageID: UUID) async -> MessagingMediaDelivery
    func recomposeAfterMembersChanged(clientMessageID: UUID) async -> MessagingMediaDelivery
    func open(_ message: MessagingWireMessage) async throws -> MessagingPreparedMedia
    func invalidate() async
}

/// Capacité additive **interne** (#97) : signaler au runtime les médias dont la
/// référence serveur vient d'être supprimée, purgée ou rendue hors de la limite
/// lisible. Elle n'est pas une méthode du protocole UI gelé : le workspace la
/// découvre par cast optionnel et les compositions qui ne l'implémentent pas
/// restent valides.
protocol MessagingMediaRevocationReceiving: Sendable {
    /// Purge les copies connues et bloque les lectures en vol de ces médias.
    /// Ne supprime jamais les intentions encore à vérifier et ne promet aucun
    /// effacement physique.
    func revoke(mediaIDs: [UUID], conversationID: UUID) async
}

/// Capacité additive **interne** (#473) : obtenir la miniature protégée d'un média image
/// déjà autorisé dans le fil, sans l'ouvrir. Elle n'est pas une méthode du protocole UI gelé :
/// l'interface la découvre par cast optionnel et les compositions qui ne l'implémentent pas
/// restent valides (la bulle affiche alors un état « indisponible » sans reprise).
///
/// Contrat : les octets rendus sont une miniature JPEG ou PNG bornée (≤ 512 px par axe,
/// ≤ 128 Kio) issue du cache protégé. Si elle y manque, l'implémentation télécharge
/// l'original autorisé, le valide, produit la miniature et la met en cache chiffré. Aucune
/// URL, aucun fichier en clair, aucun cache standard. Un PDF est refusé (`invalidFormat`).
/// Une invalidation, une révocation ou un changement de contexte survenus pendant
/// l'opération se traduisent par un refus, jamais par une miniature rendue.
protocol MessagingMediaThumbnailProviding: Sendable {
    func thumbnail(for message: MessagingWireMessage) async throws -> Data
}
