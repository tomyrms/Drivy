import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { describe, expect, it } from 'vitest';

// Deuxième audit de cohérence du 02/12/2026, chantier Web 2 : barre du portail (W07, W19) et annuaire Élèves (W03).
const portal = join(import.meta.dirname, '../client/portal');
const css = readFileSync(join(portal, 'portal.css'), 'utf8');
const rule = (selector: string, source = css) => {
  const escaped = selector.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
  return [...source.matchAll(new RegExp(`(?:^|[}\\n])\\s*${escaped}\\s*\\{([^}]*)\\}`, 'g'))].map(match => match[1]!).join(';');
};
const block = (prelude: string) => {
  const start = css.indexOf(prelude);
  if (start < 0) return '';
  let depth = 0;
  for (let index = css.indexOf('{', start); index < css.length; index++) {
    if (css[index] === '{') depth++;
    if (css[index] === '}' && --depth === 0) return css.slice(start, index + 1);
  }
  return '';
};

describe('barre du portail', () => {
  it('passe à la ligne au lieu de déborder quand le texte est agrandi (W19)', () => {
    expect(rule('.portal-topbar')).toMatch(/flex-wrap:\s*wrap/);
    const end = rule('.portal-topbar-end');
    expect(end).toMatch(/flex-wrap:\s*wrap/);
    expect(end).not.toMatch(/flex-shrink:\s*0/);
  });
  it('place l’école sur sa propre rangée selon la place de la barre en rem, et ne coupe plus son nom (W07)', () => {
    expect(rule('.portal-topbar')).toMatch(/container:\s*portal-topbar\s*\/\s*inline-size/);
    const rows = block('@container portal-topbar (width < 60rem)');
    expect(rows).not.toBe('');
    expect(rule('.portal-school', rows)).toMatch(/order:\s*3/);
    expect(rule('.portal-school', rows)).toMatch(/flex-basis:\s*100%/);
    expect(rule('.portal-school span', rows)).toMatch(/white-space:\s*normal/);
  });
});

describe('annuaire Élèves (W03)', () => {
  const page = readFileSync(join(portal, 'learners/learner-page.tsx'), 'utf8');
  it('annonce chaque rangée comme un bouton dans un élément de liste', () => {
    expect(page).not.toMatch(/role="listitem"/);
    expect(page).toMatch(/<ul className="student-directory" aria-label="Dossiers élèves">/);
    expect(page).toMatch(/<li key=\{learner\.id\}><button type="button" className="student-directory-row" data-learner-id=\{learner\.id\}/);
  });
  it('rend le focus à la rangée ouverte, avec repli sur le titre', () => {
    expect(page).toMatch(/\[data-learner-id="\$\{focusId\}"\]/);
    expect(page).toMatch(/\(row \?\? heading\.current\)\?\.focus/);
  });
});
