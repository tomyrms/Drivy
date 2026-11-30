"""Tests locaux sans systemd : python -m unittest discover -s infra/deploy -p test_web_service_unit.py.

Garantie visée : après une coupure de l'hôte, le web ne doit jamais être abandonné par systemd parce que Keycloak
répond plus tard que lui (incident du 26/11/2026 : trois échecs en 48 s, StartLimitBurst=3, /app en 502 jusqu'au 30/11).
"""
from pathlib import Path
import unittest

UNIT = Path(__file__).with_name('drivy-refonte-web.service')
IDENTITY = 'drivy-refonte-identity.service'


def directives(path: Path) -> dict[str, dict[str, list[str]]]:
    """Lit une unité systemd : une directive répétée garde toutes ses valeurs, les commentaires sont ignorés."""
    sections: dict[str, dict[str, list[str]]] = {}
    current = None
    for raw in path.read_text(encoding='utf-8').splitlines():
        line = raw.strip()
        if not line or line.startswith(('#', ';')):
            continue
        if line.startswith('[') and line.endswith(']'):
            current = sections.setdefault(line[1:-1], {})
            continue
        key, _, value = line.partition('=')
        assert current is not None, 'directive hors section : ' + line
        current.setdefault(key.strip(), []).append(value.strip())
    return sections


def words(section: dict[str, list[str]], key: str) -> list[str]:
    return [word for value in section.get(key, []) for word in value.split()]


class WebUnitTests(unittest.TestCase):
    def setUp(self):
        self.unit = directives(UNIT)

    def test_is_never_given_up_after_repeated_failures(self):
        self.assertEqual(self.unit['Unit'].get('StartLimitIntervalSec'), ['0'])
        self.assertNotIn('StartLimitBurst', self.unit['Unit'])
        self.assertNotIn('StartLimitBurst', self.unit['Service'])
        self.assertNotIn('StartLimitIntervalSec', self.unit['Service'])

    def test_restarts_on_failure_after_a_spaced_out_delay(self):
        self.assertIn(self.unit['Service'].get('Restart'), (['on-failure'], ['always']))
        self.assertEqual(self.unit['Service'].get('RestartSec'), ['15'])

    def test_starts_after_the_identity_provider_of_the_same_container_without_depending_on_it(self):
        self.assertTrue(UNIT.with_name(IDENTITY).is_file())
        self.assertIn(IDENTITY, words(self.unit['Unit'], 'After'))
        self.assertIn(IDENTITY, words(self.unit['Unit'], 'Wants'))
        # Requires/BindsTo arrêteraient le web avec Keycloak : la boucle de main.ts suffit à attendre son retour.
        self.assertNotIn(IDENTITY, words(self.unit['Unit'], 'Requires') + words(self.unit['Unit'], 'BindsTo'))

    def test_keeps_the_ingress_dependency_and_the_compiled_entry_point(self):
        self.assertIn('drivy-refonte-ingress.service', words(self.unit['Unit'], 'Requires'))
        self.assertEqual(self.unit['Service'].get('ExecStart'),
                         ['/opt/drivy-refonte/runtime/node/bin/node dist/server/main.js'])

    def test_unit_file_uses_unix_line_endings(self):
        self.assertNotIn(b'\r', UNIT.read_bytes())


if __name__ == '__main__':
    unittest.main()
