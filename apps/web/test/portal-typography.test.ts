import { readdirSync, readFileSync } from 'node:fs';
import { join, relative } from 'node:path';
import { describe, expect, it } from 'vitest';

// Audit de cohérence du 01/12/2026, constats 2, 3, 5 et 6 : une échelle typographique commune et un seul titre de page.
const portal = join(import.meta.dirname, '../client/portal');
const sheets = (dir: string): string[] => readdirSync(dir, { withFileTypes: true })
  .flatMap(entry => entry.isDirectory() ? sheets(join(dir, entry.name)) : entry.name.endsWith('.css') ? [join(dir, entry.name)] : []);
const files = sheets(portal).map(path => ({ name: relative(portal, path).replaceAll('\\', '/'), css: readFileSync(path, 'utf8') }));
const scale = ['caption', 'meta', 'body', 'lead', 'heading', 'title', 'display', 'page'];
// Le code d'invitation est un affichage à lire à voix haute, à part de l'échelle ; `inherit` ne fixe aucune taille.
const allowed = new Set(['invitations/invitations.css:clamp(28px, 6vw, 40px)', 'subscription/subscription.css:inherit']);

describe('échelle typographique du portail', () => {
  it('déclare les jetons dans portal.css', () => {
    const root = files.find(file => file.name === 'portal.css')!.css;
    for (const token of scale) expect(root).toMatch(new RegExp(`--text-${token}:`));
  });
  it('n’écrit aucune taille de texte littérale dans les feuilles de page', () => {
    const literal = files.flatMap(({ name, css }) => [...css.matchAll(/font-size:\s*([^;}]+)/g)]
      .map(match => match[1]!.trim().replace(/\s*!important$/, ''))
      .filter(value => !/^var\(--text-[a-z]+\)$/.test(value) && !allowed.has(`${name}:${value}`))
      .map(value => `${name}: ${value}`));
    expect(literal).toEqual([]);
  });
  it('n’utilise que des jetons déclarés et ne descend jamais sous la légende', () => {
    const used = new Set(files.flatMap(({ css }) => [...css.matchAll(/var\(--text-([a-z]+)\)/g)].map(match => match[1]!)));
    expect([...used].filter(token => !scale.includes(token))).toEqual([]);
  });
  it('ne redéfinit le titre de page que dans portal.css', () => {
    const local = files.filter(file => file.name !== 'portal.css')
      .flatMap(({ name, css }) => [...css.matchAll(/([^{}]*\bh1\b[^{}]*)\{([^}]*)\}/g)]
        .filter(match => /font-(size|weight)|letter-spacing|line-height/.test(match[2]!))
        .map(match => `${name}: ${match[1]!.trim()}`));
    expect(local).toEqual([]);
  });
  it('garde la barre d’onglets mobile à 12 px, sans interlettrage négatif ni ellipse', () => {
    const root = files.find(file => file.name === 'portal.css')!.css;
    const nav = [...root.matchAll(/([^{}]*\.portal-nav-(?:item|short)[^{}]*)\{([^}]*)\}/g)].map(match => match[2]!);
    expect(nav.join(';')).not.toMatch(/letter-spacing:\s*-|text-overflow:\s*ellipsis|font-size:(?!\s*var\(--text-caption\))/);
  });
  it('fait passer à la ligne les rendez-vous de l’agenda au lieu de les couper', () => {
    const agenda = files.find(file => file.name === 'agenda/agenda.css')!.css;
    const events = [...agenda.matchAll(/([^{}]*\.agenda-event[^{}]*)\{([^}]*)\}/g)].map(match => match[2]!).join(';');
    expect(events).not.toMatch(/text-overflow:\s*ellipsis/);
  });
});
