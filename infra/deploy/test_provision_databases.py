"""Tests locaux sans PostgreSQL : python -m unittest discover -s infra/deploy -p test_provision_databases.py.

Garantie visée (#499) : un environnement neuf reçoit les rôles techniques des migrations dès la création des bases,
avec le même fichier que celui relancé avant chaque release, et rien n'est créé si ce fichier manque.
"""
import importlib.util
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

SPEC = importlib.util.spec_from_file_location('provision_databases', Path(__file__).with_name('provision-databases.py'))
provision = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(provision)
SCRIPT = Path(__file__).with_name('prepare-technical-roles.sql')


class TechnicalRolesTests(unittest.TestCase):
    def run_main(self, technical_roles, calls):
        def psql(sql, database='postgres'):
            calls.append((database, sql))
            return '160016' if sql == 'SHOW server_version_num' else ''

        with tempfile.TemporaryDirectory() as directory, \
                patch.object(provision, 'DESTINATION', Path(directory) / 'vault.json'), \
                patch.object(provision, 'TECHNICAL_ROLES', technical_roles), \
                patch.object(provision, 'psql', side_effect=psql), \
                patch.object(provision.os, 'geteuid', create=True, return_value=0), \
                patch.object(provision.sys, 'argv', ['provision-databases.py', '--apply']), \
                patch('builtins.print'):
            provision.main()

    def test_prepares_technical_roles_in_the_application_database_after_creating_it(self):
        calls = []
        self.run_main(SCRIPT, calls)
        creation = next(index for index, (_, sql) in enumerate(calls) if 'CREATE DATABASE drivy_refonte' in sql)
        self.assertEqual(calls[-1], ('drivy_refonte', SCRIPT.read_text(encoding='utf-8')))
        self.assertLess(creation, len(calls) - 1)
        self.assertTrue(all(database == 'postgres' for database, _ in calls[:-1]))

    def test_refuses_before_any_database_step_when_the_script_is_missing(self):
        calls = []
        with self.assertRaises(RuntimeError) as raised:
            self.run_main(SCRIPT.with_name('absent-technical-roles.sql'), calls)
        self.assertEqual(calls, [])
        self.assertIn('prepare-technical-roles.sql', str(raised.exception))


if __name__ == '__main__':
    unittest.main()
