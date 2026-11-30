"""Choisit les tests iOS à jouer d'après les fichiers réellement modifiés (mode « affected=true » de Refonte · iOS).

Même règle de sûreté que scripts/qualification/changed_domains.py : au moindre doute (différence illisible ou vide,
chemin iOS inconnu, ressource, fichier supprimé, trop de suites concernées), toute la suite métier tourne avec le lot
de fumée UI. Seul un ensemble de fichiers entièrement étranger à iOS ne lance rien. Le résultat reste une sélection :
un vert ne vaut que pour ce qui a tourné. La validation finale ne passe jamais par ici : elle joue tout, iPhone et iPad.

Sorties (GITHUB_OUTPUT) : run, unit_only, unit_test_scope (all ou none), ui_test_suite (suites séparées par des espaces).
"""
from __future__ import annotations

import os
import pathlib
import re
import subprocess
import sys

IOS = 'apps/ios/'
APP = IOS + 'Drivy/'
UNIT = IOS + 'DrivyTests/'
UI = IOS + 'DrivyUITests/'
SMOKE = ('LaunchTests', 'NativeNavigationTests')
# Même plafond que scripts/ios/test-selection.sh pour une sélection UI.
MAX_UI_SUITES = 8
# Jouée seulement par les captures visuelles : test-simulator.sh l'écarte de tout lancement de tests.
VISUAL_ONLY_SUITES = {'VisualOrientationTests'}

# Outillage et dépendances : ils peuvent changer n'importe quel test. Tests métier complets et fumée UI.
TRANSVERSE_FILES = {IOS + 'project.yml', IOS + 'Package.resolved', '.node-version', 'package.json', 'package-lock.json'}
TRANSVERSE_PREFIXES = ('.github/', 'scripts/ios/', IOS + 'Packages/', IOS + 'Configuration/',
                       'scripts/qualification/verify-checkout.sh')
# Le test du vrai relais (DrivyTests/MatrixMessagingRelayIntegrationTests) démarre ce serveur et ces routes :
# tests métier complets, sans UI.
RELAY_PREFIXES = ('scripts/messaging-relay-qualification', 'scripts/qualification/messaging-media-fixtures',
                  'apps/api/src/messaging')

ACCESSIBILITY_ID = re.compile(r'accessibilityIdentifier\(\s*"((?:[^"\\]|\\.)*)"')
VIEW_TYPE = re.compile(r'\b(?:struct|class|enum)\s+([A-Z]\w*)\s*(?:<[^>]*>)?\s*:[^{]*\bView\b')
DECLARATION = re.compile(r'^(?:@\w+\s+)*(?:(?:public|internal|private|fileprivate|final)\s+)*'
                         r'(?:func|struct|class|enum|protocol|let|var)\s+([A-Za-z_]\w*)', re.MULTILINE)


def is_suite(name: str, text: str) -> bool:
    return re.search(r'\bclass\s+' + re.escape(name) + r'\s*:[^{]*\bXCTestCase\b', text) is not None


def ui_suites(root: pathlib.Path) -> dict[str, str]:
    """Suites UI jouables par une sélection : fichier X.swift déclarant la classe de test X."""
    suites = {}
    for path in sorted((root / UI).glob('*.swift')):
        text = path.read_text(encoding='utf-8')
        if path.stem not in VISUAL_ONLY_SUITES and is_suite(path.stem, text):
            suites[path.stem] = text
    return suites


def app_tokens(text: str) -> tuple[set[str], set[str]]:
    """Identifiants d'accessibilité (partie fixe avant une interpolation) et vues SwiftUI déclarées."""
    identifiers = {value.split('\\(')[0] for value in ACCESSIBILITY_ID.findall(text)}
    return {value for value in identifiers if len(value) >= 3}, set(VIEW_TYPE.findall(text))


def citing(suites: dict[str, str], identifiers: set[str], words: set[str]) -> set[str]:
    """Suites dont le texte cite un identifiant (entre guillemets, préfixe compris) ou un nom déclaré."""
    users = set()
    for name, text in suites.items():
        if any(('"' + value) in text or ("'" + value) in text for value in identifiers) \
                or any(re.search(r'\b' + re.escape(word) + r'\b', text) for word in words):
            users.add(name)
    return users


def transverse(path: str) -> bool:
    return path in TRANSVERSE_FILES or path.startswith(TRANSVERSE_PREFIXES)


def relay(path: str) -> bool:
    return path.startswith(RELAY_PREFIXES)


def decision(unit: bool, ui: list[str], reasons: list[str]) -> dict[str, object]:
    return dict(run=unit or bool(ui), unit=unit, ui=ui, reasons=reasons)


def everything(reason: str) -> dict[str, object]:
    return decision(True, list(SMOKE), [reason])


def classify(files: list[str], root: pathlib.Path) -> dict[str, object]:
    """Retourne la sélection et ses motifs, lisibles dans le résumé du job. `root` contient l'état de la tête."""
    cleaned = sorted({f.strip().replace('\\', '/') for f in files if f.strip()})
    if not cleaned:
        return everything('aucun fichier lu : tests métier complets et fumée UI')
    relevant = [f for f in cleaned if f.startswith(IOS) or transverse(f) or relay(f)]
    if not relevant:
        return decision(False, [], [f'{len(cleaned)} fichier(s) modifié(s), aucun ne touche iOS : rien à jouer'])
    suites = ui_suites(root)
    unit, smoke = False, False
    selected: set[str] = set()
    reasons = []

    def doubtful(path: str, why: str) -> None:
        nonlocal unit, smoke
        unit = smoke = True
        reasons.append(f'{path} : {why}, doute : tests métier complets et fumée')

    for path in relevant:
        target = root / path
        if transverse(path):
            unit = smoke = True
            reasons.append(f'{path} : outillage ou dépendances, tests métier complets et fumée')
        elif relay(path):
            unit = True
            reasons.append(f'{path} : relais de messagerie, tests métier complets')
        elif path.startswith(UNIT):
            unit = True
            reasons.append(f'{path} : tests métier complets')
        elif path.startswith(UI):
            name = pathlib.PurePosixPath(path)
            if name.suffix != '.swift' or '/' in path[len(UI):]:
                doubtful(path, 'fichier de test UI inattendu')
            elif not target.is_file():
                # Une suite retirée ne se joue plus ; un utilitaire retiré peut casser ses utilisateurs.
                if name.stem in suites or name.stem.endswith('Tests'):
                    reasons.append(f'{path} : suite retirée')
                else:
                    doubtful(path, 'utilitaire UI retiré')
            else:
                text = target.read_text(encoding='utf-8')
                if name.stem in VISUAL_ONLY_SUITES:
                    smoke = True
                    reasons.append(f'{path} : jouée seulement par les captures visuelles, fumée')
                elif is_suite(name.stem, text):
                    selected.add(name.stem)
                    reasons.append(f'{path} : suite {name.stem}')
                else:
                    users = citing(suites, set(), set(DECLARATION.findall(text)))
                    if not users:
                        doubtful(path, 'utilitaire UI sans utilisateur trouvé')
                    else:
                        selected |= users
                        reasons.append(f'{path} : utilitaire UI cité par ' + ' '.join(sorted(users)))
        elif path.startswith(APP):
            unit = True
            if not path.endswith('.swift'):
                doubtful(path, 'ressource de l’app')
            elif not target.is_file():
                doubtful(path, 'fichier de l’app retiré')
            else:
                users = citing(suites, *app_tokens(target.read_text(encoding='utf-8')))
                if len(users) > MAX_UI_SUITES:
                    doubtful(path, f'{len(users)} suites UI le citent')
                elif not users:
                    smoke = True
                    reasons.append(f'{path} : aucune suite UI ne le cite, tests métier complets et fumée')
                else:
                    selected |= users
                    reasons.append(f'{path} : tests métier complets, UI ' + ' '.join(sorted(users)))
        else:
            doubtful(path, 'chemin iOS non classé')

    if smoke:
        selected |= set(SMOKE)
    if len(selected) > MAX_UI_SUITES:
        reasons.append(f'{len(selected)} suites UI concernées, plus que {MAX_UI_SUITES} : tests métier complets et fumée seule')
        unit, selected = True, set(SMOKE)
    if not unit and not selected:
        # iOS touché sans rien à jouer (suite retirée seule) : compiler et lancer au moins la fumée.
        reasons.append('iOS touché sans suite restante : fumée')
        selected = set(SMOKE)
    return decision(unit, sorted(selected), reasons)


def git(*args: str) -> str:
    return subprocess.run(['git', *args], check=True, text=True, capture_output=True).stdout


def changed_files(base: str, head: str) -> list[str] | None:
    """Fichiers modifiés entre la base et la tête, renommages comptés des deux côtés ; None si illisible."""
    candidates = []
    if base and not set(base) <= set('0'):
        candidates.append(base)
    candidates.append('origin/master')
    for candidate in candidates:
        try:
            git('cat-file', '-e', candidate + '^{commit}')
            origin = git('merge-base', candidate, head).strip()
            return git('diff', '--name-only', '--no-renames', origin, head).splitlines()
        except subprocess.CalledProcessError:
            continue
    return None


def write(path: str | None, text: str) -> None:
    if path:
        with open(path, 'a', encoding='utf-8') as handle:
            handle.write(text)


def summary(result: dict[str, object]) -> str:
    ui = result['ui']
    lines = ['## Sélection iOS d’après le diff', '']
    if not result['run']:
        lines += ['Rien à jouer : aucun fichier modifié ne touche iOS.', '']
    else:
        lines += ['Sélection, pas campagne complète : un vert ne vaut que pour ce qui a tourné. iPhone seul.', '',
                  f"Tests métier : {'toute la suite (DrivyTests)' if result['unit'] else 'aucun'}", '',
                  'Suites UI : ' + (' '.join(f'`{suite}`' for suite in ui) if ui else 'aucune'), '']
    lines += ['Motifs :', ''] + [f'- {reason}' for reason in result['reasons']] + ['']
    return '\n'.join(lines)


def main() -> int:
    try:
        head = git('rev-parse', 'HEAD').strip()
        files = changed_files(os.environ.get('BASE_SHA', ''), head)
    except (OSError, subprocess.CalledProcessError):
        files = None
    root = pathlib.Path.cwd()
    result = classify(files, root) if files is not None else everything('différence illisible : tests métier complets et fumée UI')
    flag = lambda value: 'true' if value else 'false'
    ui = ' '.join(result['ui'])
    write(os.environ.get('GITHUB_OUTPUT'),
          f"run={flag(result['run'])}\nunit_only={flag(result['unit'] and not ui)}\n"
          f"unit_test_scope={'all' if result['unit'] else 'none'}\nui_test_suite={ui}\n")
    text = summary(result)
    write(os.environ.get('GITHUB_STEP_SUMMARY'), text)
    print(text)
    return 0


if __name__ == '__main__':
    sys.exit(main())
