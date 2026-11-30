"""Sélection iOS d'après le diff (affected=true) : la sûreté prime, le doute lance la suite métier et la fumée."""
from __future__ import annotations

import importlib.util
import os
import pathlib
import subprocess
import sys
import tempfile
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[2]
spec = importlib.util.spec_from_file_location('affected_tests', ROOT / 'scripts/ios/affected_tests.py')
affected_tests = importlib.util.module_from_spec(spec)
spec.loader.exec_module(affected_tests)
classify = affected_tests.classify
SMOKE = list(affected_tests.SMOKE)

SUITE = '''import XCTest

@MainActor final class {name}: XCTestCase {{
    func testSomething() {{
        let app = XCUIApplication()
        {body}
    }}
}}
'''


def suite(name: str, body: str = '') -> str:
    return SUITE.format(name=name, body=body)


class Fixture:
    """Arborescence minimale : l'app, ses suites UI et leurs utilitaires, à l'état de la tête."""

    def __init__(self, test: unittest.TestCase):
        directory = tempfile.TemporaryDirectory(prefix='drivy-affected-')
        test.addCleanup(directory.cleanup)
        self.root = pathlib.Path(directory.name)
        self.write('apps/ios/DrivyUITests/LaunchTests.swift', suite('LaunchTests', 'app.buttons["open-local-trials"].tap()'))
        self.write('apps/ios/DrivyUITests/NativeNavigationTests.swift', suite('NativeNavigationTests', 'app.buttons["profile-settings"].tap()'))
        self.write('apps/ios/DrivyUITests/SchoolAgendaUITests.swift',
                   suite('SchoolAgendaUITests', 'app.buttons["agenda-day"].tap(); tapAlertAction(in: app, identifier: "ok")'))
        self.write('apps/ios/DrivyUITests/MessagingThreadUITests.swift',
                   suite('MessagingThreadUITests', 'app.buttons["messaging.report.select.abc"].tap()'))
        self.write('apps/ios/DrivyUITests/VisualOrientationTests.swift', suite('VisualOrientationTests', 'app.buttons["agenda-day"].tap()'))
        self.write('apps/ios/DrivyUITests/AlertAction.swift',
                   'import XCTest\n\n@MainActor func tapAlertAction(in app: XCUIApplication, identifier: String) {}\n')
        self.write('apps/ios/DrivyUITests/Orphan.swift', 'import XCTest\n\nfunc unusedHelper() {}\n')
        self.write('apps/ios/Drivy/Agenda/AgendaView.swift',
                   'struct AgendaView: View {\n var body: some View { Button("Jour") {}.accessibilityIdentifier("agenda-day") }\n}\n')
        self.write('apps/ios/Drivy/Messaging/ReportView.swift',
                   'struct ReportRow: View {\n var body: some View { Text("x").accessibilityIdentifier("messaging.report.select.\\(id)") }\n}\n')
        self.write('apps/ios/Drivy/Core/Clock.swift', 'struct Clock { let now = 0 }\n')

    def write(self, path: str, text: str) -> None:
        target = self.root / path
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text(text, encoding='utf-8')


class ClassificationTests(unittest.TestCase):
    def setUp(self):
        self.fixture = Fixture(self)

    def decide(self, *files):
        result = classify(list(files), self.fixture.root)
        return result['unit'], result['ui']

    def test_nothing_runs_when_ios_is_untouched(self):
        for files in [['docs/implementation/STATUS.md'], ['apps/api/src/server.ts'], ['apps/web/client/app.tsx'], ['README.md'],
                      ['apps/api/migrations/059_example.sql', 'docs/a.md']]:
            with self.subTest(files=files):
                result = classify(files, self.fixture.root)
                self.assertFalse(result['run'])
                self.assertEqual(self.decide(*files), (False, []))

    def test_a_modified_ui_suite_runs_alone_on_the_iphone(self):
        self.assertEqual(self.decide('apps/ios/DrivyUITests/SchoolAgendaUITests.swift'), (False, ['SchoolAgendaUITests']))
        self.assertEqual(self.decide('apps/ios/DrivyUITests/SchoolAgendaUITests.swift', 'docs/a.md'), (False, ['SchoolAgendaUITests']))

    def test_unit_tests_run_the_whole_unit_suite_without_ui(self):
        self.assertEqual(self.decide('apps/ios/DrivyTests/SchoolAgendaMonthTests.swift'), (True, []))

    def test_app_file_runs_unit_tests_and_the_suites_citing_its_identifiers_or_views(self):
        self.assertEqual(self.decide('apps/ios/Drivy/Agenda/AgendaView.swift'), (True, ['SchoolAgendaUITests']))
        # Partie fixe d'un identifiant interpolé : un préfixe suffit.
        self.assertEqual(self.decide('apps/ios/Drivy/Messaging/ReportView.swift'), (True, ['MessagingThreadUITests']))
        self.fixture.write('apps/ios/DrivyUITests/SchoolBoxesUITests.swift', suite('SchoolBoxesUITests', '// AgendaView'))
        self.assertEqual(self.decide('apps/ios/Drivy/Agenda/AgendaView.swift'), (True, ['SchoolAgendaUITests', 'SchoolBoxesUITests']))

    def test_visual_only_suite_is_never_selected_by_citation(self):
        _, ui = self.decide('apps/ios/Drivy/Agenda/AgendaView.swift')
        self.assertNotIn('VisualOrientationTests', ui)
        self.assertEqual(self.decide('apps/ios/DrivyUITests/VisualOrientationTests.swift'), (False, SMOKE))

    def test_app_file_cited_by_no_suite_adds_the_smoke_batch(self):
        self.assertEqual(self.decide('apps/ios/Drivy/Core/Clock.swift'), (True, SMOKE))

    def test_ui_helper_selects_the_suites_that_call_it(self):
        self.assertEqual(self.decide('apps/ios/DrivyUITests/AlertAction.swift'), (False, ['SchoolAgendaUITests']))
        self.assertEqual(self.decide('apps/ios/DrivyUITests/Orphan.swift'), (True, SMOKE))

    def test_tooling_and_dependencies_run_unit_tests_and_smoke(self):
        for path in ['apps/ios/project.yml', 'apps/ios/Package.resolved', 'scripts/ios/test-selection.sh',
                     '.github/workflows/refonte-ios.yml', '.github/workflows/qualification-checks.yml',
                     'apps/ios/Packages/MatrixSDKCrypto/Package.swift', 'apps/ios/Configuration/Simulator.entitlements',
                     'package-lock.json', '.node-version', 'scripts/qualification/verify-checkout.sh']:
            with self.subTest(path=path):
                self.assertEqual(self.decide(path), (True, SMOKE))
                self.assertEqual(self.decide('docs/a.md', path), (True, SMOKE))

    def test_relay_inputs_run_the_whole_unit_suite(self):
        for path in ['scripts/messaging-relay-qualification.mts', 'apps/api/src/messaging-routes.ts',
                     'scripts/qualification/messaging-media-fixtures.mts']:
            with self.subTest(path=path):
                self.assertEqual(self.decide(path), (True, []))

    def test_doubt_runs_unit_tests_and_smoke(self):
        for path in ['apps/ios/Drivy/Resources/Assets.xcassets/icon.svg', 'apps/ios/Drivy/Info.plist',
                     'apps/ios/Drivy/Removed.swift', 'apps/ios/README.md', 'apps/ios/DrivyUITests/Fixtures/data.json',
                     'apps/ios/DrivyUITests/RemovedHelper.swift']:
            with self.subTest(path=path):
                self.assertEqual(self.decide(path), (True, SMOKE))

    def test_doubt_keeps_the_suites_already_selected(self):
        unit, ui = self.decide('apps/ios/Drivy/Info.plist', 'apps/ios/DrivyUITests/SchoolAgendaUITests.swift')
        self.assertTrue(unit)
        self.assertEqual(ui, sorted(SMOKE + ['SchoolAgendaUITests']))

    def test_a_removed_suite_alone_still_compiles_and_runs_the_smoke_batch(self):
        self.assertEqual(self.decide('apps/ios/DrivyUITests/RemovedFlowUITests.swift'), (False, SMOKE))

    def test_more_than_eight_suites_falls_back_to_unit_tests_and_smoke(self):
        names = [f'Flow{index}UITests' for index in range(9)]
        for name in names:
            self.fixture.write(f'apps/ios/DrivyUITests/{name}.swift', suite(name, 'app.buttons["agenda-day"].tap()'))
        self.assertEqual(self.decide('apps/ios/Drivy/Agenda/AgendaView.swift'), (True, SMOKE))
        self.assertEqual(self.decide(*[f'apps/ios/DrivyUITests/{name}.swift' for name in names]), (True, SMOKE))
        # Huit suites restent une sélection.
        self.assertEqual(self.decide(*[f'apps/ios/DrivyUITests/{name}.swift' for name in names[:8]]), (False, sorted(names[:8])))

    def test_empty_or_blank_input_runs_unit_tests_and_smoke(self):
        self.assertEqual(self.decide(), (True, SMOKE))
        self.assertEqual(self.decide('', '  '), (True, SMOKE))

    def test_windows_separators_are_normalised(self):
        self.assertEqual(self.decide('apps\\ios\\DrivyUITests\\SchoolAgendaUITests.swift'), (False, ['SchoolAgendaUITests']))
        self.assertEqual(self.decide('docs\\a.md'), (False, []))

    def test_real_repository_selection_is_within_the_selection_limits(self):
        """Chaque fichier Swift de l'app donne une sélection acceptée par test-selection.sh."""
        for path in sorted((ROOT / 'apps/ios/Drivy').rglob('*.swift'))[:400]:
            relative = path.relative_to(ROOT).as_posix()
            result = classify([relative], ROOT)
            with self.subTest(path=relative):
                self.assertTrue(result['unit'])
                self.assertTrue(1 <= len(result['ui']) <= 8)
                for name in result['ui']:
                    self.assertTrue((ROOT / 'apps/ios/DrivyUITests' / (name + '.swift')).is_file())

    def test_real_smoke_suites_exist(self):
        for name in SMOKE:
            text = (ROOT / 'apps/ios/DrivyUITests' / (name + '.swift')).read_text(encoding='utf-8')
            self.assertTrue(affected_tests.is_suite(name, text), name)


class GitSelectionTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory(prefix='drivy-affected-git-')
        self.addCleanup(directory.cleanup)
        outputs = tempfile.TemporaryDirectory(prefix='drivy-affected-out-')
        self.addCleanup(outputs.cleanup)
        self.outputs = pathlib.Path(outputs.name)
        self.root = pathlib.Path(directory.name)
        self.git('init', '-q', '-b', 'master')
        self.commit('apps/ios/DrivyUITests/LaunchTests.swift', suite('LaunchTests'))
        self.commit('apps/ios/DrivyUITests/NativeNavigationTests.swift', suite('NativeNavigationTests'))
        self.commit('apps/ios/DrivyUITests/SchoolAgendaUITests.swift', suite('SchoolAgendaUITests'))

    def git(self, *args):
        return subprocess.run(['git', '-c', 'user.name=Test', '-c', 'user.email=test@example.invalid', '-c', 'commit.gpgsign=false', *args],
                              cwd=self.root, check=True, text=True, capture_output=True).stdout.strip()

    def commit(self, path, content='x'):
        target = self.root / path
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text(content, encoding='utf-8')
        self.git('add', '-A')
        self.git('commit', '-q', '-m', path)
        return self.git('rev-parse', 'HEAD')

    def run_main(self, **environment):
        output = self.outputs / 'github-output.txt'
        summary = self.outputs / 'github-summary.txt'
        for path in (output, summary):
            path.unlink(missing_ok=True)
        env = {key: value for key, value in os.environ.items() if key not in {'BASE_SHA'}}
        env.update(GITHUB_OUTPUT=str(output), GITHUB_STEP_SUMMARY=str(summary), PYTHONIOENCODING='utf-8', **environment)
        code = subprocess.run([sys.executable, '-B', str(ROOT / 'scripts/ios/affected_tests.py')], cwd=self.root, env=env,
                              text=True, capture_output=True, encoding='utf-8')
        self.assertEqual(code.returncode, 0, code.stderr)
        values = dict(line.split('=', 1) for line in output.read_text(encoding='utf-8').splitlines())
        self.summary = summary.read_text(encoding='utf-8')
        return values

    def branch(self):
        self.git('update-ref', 'refs/remotes/origin/master', 'HEAD')
        self.git('checkout', '-q', '-b', 'claude/feature')

    def test_branch_is_compared_with_its_merge_base_on_origin_master(self):
        self.branch()
        self.commit('apps/ios/DrivyUITests/SchoolAgendaUITests.swift', suite('SchoolAgendaUITests', '// changé'))
        self.assertEqual(self.run_main(), dict(run='true', unit_only='false', unit_test_scope='none', ui_test_suite='SchoolAgendaUITests'))
        self.assertIn('Sélection', self.summary)
        self.assertIn('`SchoolAgendaUITests`', self.summary)
        self.commit('apps/ios/DrivyTests/A.swift')
        self.assertEqual(self.run_main(), dict(run='true', unit_only='false', unit_test_scope='all', ui_test_suite='SchoolAgendaUITests'))

    def test_unit_only_when_only_unit_tests_change(self):
        self.branch()
        self.commit('apps/ios/DrivyTests/A.swift')
        self.assertEqual(self.run_main(), dict(run='true', unit_only='true', unit_test_scope='all', ui_test_suite=''))

    def test_nothing_to_run_outside_ios(self):
        self.branch()
        self.commit('docs/a.md')
        self.assertEqual(self.run_main(), dict(run='false', unit_only='false', unit_test_scope='none', ui_test_suite=''))
        self.assertIn('Rien à jouer', self.summary)

    def test_tooling_change_runs_unit_tests_and_smoke(self):
        self.branch()
        self.commit('scripts/ios/test-selection.sh')
        self.assertEqual(self.run_main(), dict(run='true', unit_only='false', unit_test_scope='all',
                                               ui_test_suite='LaunchTests NativeNavigationTests'))

    def test_master_moving_on_does_not_select_its_changes(self):
        self.branch()
        self.commit('apps/ios/DrivyUITests/SchoolAgendaUITests.swift', suite('SchoolAgendaUITests', '// changé'))
        self.git('checkout', '-q', 'master')
        self.commit('apps/ios/DrivyTests/B.swift')
        self.git('update-ref', 'refs/remotes/origin/master', 'HEAD')
        self.git('checkout', '-q', 'claude/feature')
        self.assertEqual(self.run_main()['ui_test_suite'], 'SchoolAgendaUITests')
        self.assertEqual(self.run_main()['unit_test_scope'], 'none')

    def test_unreadable_base_runs_unit_tests_and_smoke(self):
        self.commit('docs/a.md')
        for base in ['', '0' * 40, 'f' * 40]:
            with self.subTest(base=base):
                self.assertEqual(self.run_main(BASE_SHA=base), dict(run='true', unit_only='false', unit_test_scope='all',
                                                                    ui_test_suite='LaunchTests NativeNavigationTests'))

    def test_explicit_base_sha_is_honoured(self):
        self.branch()
        first = self.commit('apps/ios/DrivyTests/A.swift')
        self.commit('apps/ios/DrivyUITests/SchoolAgendaUITests.swift', suite('SchoolAgendaUITests', '// changé'))
        self.assertEqual(self.run_main(BASE_SHA=first)['unit_test_scope'], 'none')


if __name__ == '__main__':
    unittest.main()
