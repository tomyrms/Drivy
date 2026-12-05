import { renderToStaticMarkup } from 'react-dom/server';
import { randomUUID } from 'node:crypto';
import { describe, expect, it } from 'vitest';
import { ConsoleContext, type ConsoleContextValue } from '../client/console/context';
import type { Member } from '../client/protocol';
import { Switch } from '../client/components/ui/switch';
import { CommandFeedback } from '../client/portal/components/feedback';
import { CommandFeedback as AgendaCommandFeedback } from '../client/portal/agenda/presentation';

/**
 * Deuxième audit de cohérence web du 2 décembre 2026, chantier « formulaires et états communs » (W06, W14).
 * Rendus du composant commun : le ton, le symbole et l'urgence d'annonce distinguent succès, attente et refus.
 * W05, W09, W11 et W13 sont vérifiés dans l'aperçu (navigateur, 375 px, clair et sombre). Données synthétiques.
 */
const schoolId = randomUUID();
const member: Member = { membershipId: randomUUID(), schoolId, schoolName: 'École du Léman', roles: ['ADMIN'], grants: [], accessEpoch: 1 };
const context: ConsoleContextValue = {
  schoolId, me: { personId: randomUUID(), displayName: 'Luc Martin', version: 1, memberships: [member] }, membership: member,
  school: { id: schoolId, schoolId, version: 1, name: 'École du Léman', timeZone: 'Europe/Zurich', status: 'ACTIVE', contactEmail: 'ecole@example.test', contactPhone: null,
    configurationVersion: 1, modules: { gpsEnabled: false, packsEnabled: false, collectiveCoursesEnabled: false, courseOffersVisibleByDefault: false } } as ConsoleContextValue['school'],
  canConfigureCatalog: false, drafts: new Map(), reloadSchool: async () => undefined, csrf: () => 'csrf', refreshCsrf: async () => 'csrf', navigate: () => undefined, login: () => undefined,
};
const render = (node: React.ReactNode) => renderToStaticMarkup(<ConsoleContext.Provider value={context}>{node}</ConsoleContext.Provider>);

describe('W14 · retour de commande commun', () => {
  it('un succès est annoncé poliment, aux couleurs de succès, avec son symbole', () => {
    const html = render(<CommandFeedback outcome={{ tone: 'success', title: 'Confirmé par l’école', message: 'L’absence est ajoutée.' }} />);
    expect(html).toContain('role="status"');
    expect(html).not.toContain('role="alert"');
    expect(html).toContain('bg-success-surface');
    expect(html).toContain('lucide-circle-check');
  });

  it('une demande en attente de confirmation est un avertissement annoncé poliment', () => {
    const html = render(<CommandFeedback outcome={null} blocked="Une demande sur ces horaires attend sa confirmation." />);
    expect(html).toContain('Confirmation en attente');
    expect(html).toContain('role="status"');
    expect(html).toContain('bg-warning-surface');
    expect(html).toContain('lucide-triangle-alert');
  });

  it('un refus reste assertif, au ton destructif, et garde « Se reconnecter » quand la session a expiré', () => {
    const html = render(<CommandFeedback outcome={{ tone: 'error', title: 'Modification refusée', message: 'Reconnectez-vous.', needsLogin: true, code: 'REAUTH_REQUIRED' }} />);
    expect(html).toContain('role="alert"');
    expect(html).toContain('text-destructive');
    expect(html).toContain('lucide-circle-alert');
    expect(html).toContain('Se reconnecter');
  });

  it('Planning, agenda et cours utilisent ce même composant', () => {
    expect(AgendaCommandFeedback).toBe(CommandFeedback);
  });
});

describe('W06 · Switch', () => {
  it('offre une cible de 44 × 44 px autour de la piste dessinée', () => {
    const html = renderToStaticMarkup(<Switch checked aria-label="Rappels de cours" />);
    expect(html).toContain('size-[44px]');
    expect(html).toContain('w-[32px]');
    expect(html).toContain('role="switch"');
  });
});
