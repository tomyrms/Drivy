import { z } from 'zod';
import { acceptInvitationBody, createInvitationBody, operationBody, platformExcludedAccess, platformLevel, platformRights, previewInvitationBody } from './platform-model.js';

/**
 * Extension exécutable du dépôt (R01-T01, #453) : l'OpenAPI canonique 3.11.0 reste immuable et ne reçoit aucune route de plateforme.
 * Ces schémas sont la source unique des frontières servies par `src/platform.ts` ; `contracts/platform-operators.json` en est la projection.
 * Aucun code d'invitation, aucune empreinte de code, aucun jeton ni adresse complète n'apparaît dans une projection : seule l'adresse masquée.
 */
export const platformErrorCodes = ['INVALID_REQUEST', 'AUTHENTICATION_REQUIRED', 'PLATFORM_OPERATOR_REQUIRED', 'NOT_FOUND', 'PRECONDITION_REQUIRED',
  'VERSION_CONFLICT', 'IDEMPOTENCY_MISMATCH', 'LAST_PLATFORM_OPERATOR', 'PLATFORM_OPERATOR_REVOKED', 'PLATFORM_OPERATOR_EXISTS',
  'PLATFORM_ALREADY_MEMBER', 'PLATFORM_INVITATION_PENDING', 'PLATFORM_INVITATION_USED', 'PLATFORM_INVITATION_REVOKED', 'PLATFORM_INVITATION_EXPIRED',
  'PLATFORM_INVITATION_CLOSED', 'PLATFORM_INVITATION_INVALID', 'PLATFORM_INVITATION_EMAIL_MISMATCH', 'PLATFORM_CODE_TAKEN',
  'EMAIL_VERIFICATION_REQUIRED', 'INVITATION_CODE_ATTEMPTS', 'SERVICE_UNAVAILABLE',
  // Écoles clientes et codes d'ouverture (R01-T02).
  'INVALID_CURSOR', 'CLIENT_CODE_PENDING', 'CLIENT_SCHOOL_LINKED', 'CLIENT_SCHOOL_ALREADY_LINKED', 'OPENING_CODE_TAKEN', 'OPENING_LINK_USED', 'OPENING_LINK_REVOKED',
  // Offres, attributions et ajustements de modules (R01-T03).
  'OFFER_NAME_TAKEN', 'OFFER_ARCHIVED', 'OFFER_NOT_ARCHIVED', 'EFFECTIVE_DATE_PAST', 'ASSIGNMENT_NOT_PENDING', 'ADJUSTMENT_REQUIRES_OFFER', 'ADJUSTMENT_NO_EFFECT',
  'ADJUSTMENT_ACTIVE', 'ADJUSTMENT_NOT_ACTIVE', 'MODULE_UNKNOWN',
  // Cycle commercial, facturation, règlements, relances et suspensions (R01-T04 à T09).
  'ALERT_CLOSED', 'ALLOCATION_FIXED', 'ALLOCATION_RELEASED', 'BILLING_ACTIVE', 'BILLING_CONTACT_MISSING', 'BILLING_ISSUER_MISSING',
  'BILLING_MAIL_NOT_CONFIGURED', 'BILLING_NOT_ACTIVE', 'BILLING_NOT_READY', 'CLIENT_TERMINATED', 'COMMERCIAL_ACCESS_REQUIRED',
  'COMMERCIAL_CLIENT_MISSING', 'DASHBOARD_PERIOD_INVALID', 'DOCUMENT_UNAVAILABLE', 'DUNNING_EXCEPTION_ACTIVE', 'DUNNING_EXCEPTION_CLOSED',
  'DUNNING_EXCEPTION_DATE', 'DUNNING_EXCEPTION_INVALID', 'DUNNING_POLICY_INVALID', 'DUNNING_STEP_CLOSED', 'INVOICE_ALREADY_SENT', 'INVOICE_CREDITED',
  'INVOICE_DELIVERY_ACTIVE', 'INVOICE_DELIVERY_CREDITED', 'INVOICE_DELIVERY_PREVIEW_CHANGED', 'INVOICE_DELIVERY_RESEND_REQUIRED', 'INVOICE_DELIVERY_SETTLED', 'INVOICE_DOCUMENT_STALE',
  'INVOICE_EXISTS', 'INVOICE_FIXED', 'INVOICE_ISSUER_ADDRESS', 'INVOICE_NOTHING_DUE', 'INVOICE_NOT_CREDITABLE', 'INVOICE_NOT_DRAFT',
  'INVOICE_NOT_ISSUED', 'INVOICE_PAID', 'INVOICE_PAYMENT_ACCOUNT', 'INVOICE_PERIOD_FUTURE', 'INVOICE_PERIOD_INVALID', 'INVOICE_PERIOD_PAUSED',
  'INVOICE_PERIOD_TERMINATED', 'INVOICE_QR_INVALID', 'INVOICE_RECIPIENT_ADDRESS', 'INVOICE_RECIPIENT_INCOMPLETE', 'INVOICE_SENT_DATE',
  'INVOICE_TERMS_CHANGED', 'PAID_START_EXISTS', 'PAID_START_INVOICED', 'PAID_START_MISSING', 'PAID_START_STARTED', 'PAYMENT_ALLOCATED',
  'PAYMENT_ALLOCATION_MODE', 'PAYMENT_CURRENCY', 'PAYMENT_DATE_FUTURE', 'PAYMENT_EXCEEDS_AVAILABLE', 'PAYMENT_EXCEEDS_BALANCE', 'PAYMENT_FIXED',
  'PAYMENT_INVOICE_INVALID', 'PAYMENT_OTHER_CLIENT', 'PAYMENT_POSSIBLE_DUPLICATE', 'PAYMENT_REGULARIZED', 'PAYMENT_UNCHANGED', 'PAYMENT_VOIDED',
  'REGULARIZATION_CANCELLED', 'REGULARIZATION_FIXED', 'REQUEST_ALREADY_OPEN', 'REQUEST_CLOSED', 'REQUEST_DATE_FUTURE', 'SCHOOL_ARCHIVED',
  'SUSPENSION_ACTIVE', 'SUSPENSION_DEBT_REMAINING', 'SUSPENSION_FIXED', 'SUSPENSION_HOLD', 'SUSPENSION_LIFTED', 'SUSPENSION_NO_DEBT',
  'SUSPENSION_NO_SCHOOL', 'TERMINATION_CONFIRMED', 'TERMINATION_DATE_UNCHANGED', 'TERMINATION_EFFECTIVE', 'TERMS_EXCEPTION_REASON_REQUIRED',
  'TERMS_INCOMPLETE', 'TRIAL_CHANGE_INVALID', 'TRIAL_CLOSED', 'TRIAL_END_INVALID', 'TRIAL_END_PAST', 'TRIAL_EXISTS', 'TRIAL_EXTEND_INVALID',
  'TRIAL_MISSING', 'TRIAL_NOT_RUNNING'] as const;
export type PlatformErrorCode = typeof platformErrorCodes[number];

const timestamp = z.iso.datetime();
const version = z.number().int().min(1);

export const platformRightsSchema = z.object({
  level: z.literal(platformLevel),
  rights: z.array(z.enum(platformRights)).min(1),
  notGranted: z.array(z.enum(platformExcludedAccess)).min(1)
}).strict();

export const platformOperatorSchema = z.object({
  id: z.uuid(), displayName: z.string().min(1).max(200), maskedEmail: z.string().nullable(), level: z.literal(platformLevel),
  status: z.enum(['ACTIVE', 'REVOKED']), addedVia: z.enum(['BOOTSTRAP', 'INVITATION']), joinedAt: timestamp, revokedAt: timestamp.nullable(),
  version, self: z.boolean()
}).strict();

export const platformInvitationSchema = z.object({
  id: z.uuid(), status: z.enum(['AVAILABLE', 'USED', 'REVOKED', 'EXPIRED']), level: z.literal(platformLevel), maskedEmail: z.string(),
  createdAt: timestamp, expiresAt: timestamp, version, usedAt: timestamp.nullable(), revokedAt: timestamp.nullable(), createdByName: z.string().nullable()
}).strict();

export const platformJournalEntrySchema = z.object({
  id: z.uuid(), occurredAt: timestamp, actorKind: z.enum(['OPERATOR', 'SYSTEM']), actorName: z.string().min(1).max(200),
  action: z.string().regex(/^[A-Z][A-Z0-9_]{2,63}$/), result: z.enum(['SUCCESS', 'REFUSED']), reasonCode: z.string().nullable(),
  schoolId: z.uuid().nullable(), subject: z.object({ type: z.string(), id: z.uuid() }).strict().nullable(), operationId: z.uuid().nullable(),
  changes: z.record(z.string(), z.unknown())
}).strict();

export const platformMeSchema = platformRightsSchema.extend({ operator: platformOperatorSchema }).strict();
export const platformOperatorsSchema = z.object({ items: z.array(platformOperatorSchema) }).strict();
export const platformInvitationsSchema = z.object({ items: z.array(platformInvitationSchema) }).strict();
export const platformJournalSchema = z.object({ items: z.array(platformJournalEntrySchema), nextCursor: z.string().nullable() }).strict();
export const platformPreviewSchema = platformRightsSchema.extend({
  status: z.literal('AVAILABLE'), maskedEmail: z.string(), expiresAt: timestamp, matchesAccount: z.boolean(), alreadyMember: z.boolean()
}).strict();
export const platformOperationSchema = z.object({
  operationId: z.uuid(), kind: z.string().regex(/^[A-Z][A-Z0-9_]{2,63}$/), statusCode: z.number().int().min(200).max(299), result: z.unknown()
}).strict();

const envelope = <T extends z.ZodType>(data: T) => z.object({ data, requestId: z.uuid(), serverTime: timestamp }).strict();
export const platformMeEnvelope = envelope(platformMeSchema);
export const platformOperatorsEnvelope = envelope(platformOperatorsSchema);
export const platformInvitationsEnvelope = envelope(platformInvitationsSchema);
export const platformInvitationEnvelope = envelope(platformInvitationSchema);
export const platformOperatorEnvelope = envelope(platformOperatorSchema);
export const platformJournalEnvelope = envelope(platformJournalSchema);
export const platformPreviewEnvelope = envelope(platformPreviewSchema);
export const platformOperationEnvelope = envelope(platformOperationSchema);

/** Corps d'erreur commun (application/problem+json), borné aux codes réellement émis sur les routes de la plateforme. */
export const platformErrorSchema = z.object({
  type: z.string(), title: z.string(), status: z.number().int().min(400).max(599), code: z.enum(platformErrorCodes), requestId: z.uuid()
}).strict();

export { acceptInvitationBody, createInvitationBody, operationBody, previewInvitationBody };
