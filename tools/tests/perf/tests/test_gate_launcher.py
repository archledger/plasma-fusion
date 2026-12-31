#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
"""Exercise the real analyzer and gate CLI on synthetic session files."""
import json
import os
from pathlib import Path
import pwd
import shutil
import subprocess
import sys
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import analyze_ab  # noqa: E402
from launcher_timing import CONTRACT  # noqa: E402
from test_launcher_timing import event  # noqa: E402

PERF = Path(__file__).resolve().parents[1]


class GateLauncherTest(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.run = self.root / 'run'
        self.run.mkdir()
        marks = {'begin': 0, 'sweep0': 3, 'sweep1': 4, 'sweep-events-900': 4}
        labels = {'settled': 0.5, 'idle0': 1, 'idle1': 2, 'sweep0': 3, 'sweep1': 4, 'end': 60}
        windows, frames = [], []
        for group, first in (('launcher', 10), ('qs', 22), ('alttab', 34), ('ov', 46)):
            for i in range(1, 4):
                at = first + (i - 1) * 4
                name = f'{group}{i}'
                marks[name] = at
                marks[name + '-close'] = at + 1.5
                labels[name + '-0'] = at - 0.01
                labels[name + '-1'] = at + 3
                # The legacy selector accepts the earlier full-screen dimmer.
                cls = 'org.kde.kwin' if group == 'alttab' else 'org.kde.plasmashell'
                windows.append(f'   string "PFPERF added {int((1000 + at) * 1000 + 40)} {cls}|plasmashell||||id"')
                if group == 'launcher':
                    windows.append(event((1000 + at) * 1000 + 40, name + '-dimmer', 0).strip())
                    windows.append(event((1000 + at) * 1000 + 100, name).strip())
                for offset, render in ((0.05, 0.03), (0.13, 0.09), (0.15, 0.14)):
                    present = round((at + offset) * 1e9)
                    frames.append(f'{present},{present},{round((at + render) * 1e9)},{present - 1000},0,0,0,0,0')
        (self.run / 'arm.txt').write_text('arm=fusion\n')
        (self.run / 'dbusmon.log').write_text('\n'.join(windows) + '\n')
        (self.run / 'marks.jsonl').write_text(''.join(
            json.dumps({'mark': name, 'epoch': at + 1000, 'mono': at}) + '\n'
            for name, at in marks.items()))
        (self.run / 'stats.jsonl').write_text(''.join(
            json.dumps({'label': name, 'mono': at, 'clk_tck': 100,
                        'cpu': [0, 0, 0, int(at * 10_000), 0, 0, 0, 0, 0, 0],
                        'load': [0, 0, 0], 'procs': [
                            {'comm': comm, 'pid': pid, 'ticks': 0, 'Pss': 1024, 'VmRSS': 1024}
                            for pid, comm in ((1, 'plasmashell'), (2, 'kwin_wayland'))]}) + '\n'
            for name, at in labels.items()))
        (self.run / 'kwin perf statistics Virtual-0.csv').write_text(
            'target,present,start,end,a,b,c,d,e\n' + '\n'.join(frames) + '\n')
        self.budget = self.root / 'budget.json'
        self.budget.write_text(json.dumps({'metrics': {
            name: {'label': name, 'unit': 'ms', 'budget': {'default': 50},
                   'noise': {'abs': 1, 'rel': 0.01}}
            for name in ('launcher_first_frame_ms', 'launcher_settled_ms')}}))

    def gate(self, *args, extra_runs=()):
        return subprocess.run([sys.executable, str(PERF / 'gate.py'), '--geometry', 'test',
                               '--budget', str(self.budget), *args, str(self.run), *map(str, extra_runs)],
                              text=True, capture_output=True, check=False)

    def driver(self, fault, *args, arm='fusion', target='reference.json', unprivileged=False, umask=-1):
        # A private tools tree has no remote.sh and never sources the real host helpers.
        perf = self.root / 'tools/tests/perf'
        perf.mkdir(parents=True, exist_ok=True)
        for name in ('run.sh', 'gate.py', 'analyze_ab.py', 'launcher_timing.py'):
            shutil.copy(PERF / name, perf)
        shutil.copy(self.budget, perf)
        (self.root / 'stage/.local/share/plasma').mkdir(parents=True, exist_ok=True)
        lib = perf.parent / 'lib'
        lib.mkdir(exist_ok=True)
        (lib / 'common.sh').write_text(r'''
HOST=fake
SLOT=()
slot_prefix() { :; }
make_seed() { mkdir -p "$3"; }
hssh() { echo 0; }
session_in_use() { return 1; }
slot_note() { :; }
host_packages() { :; }
pf_vslot() { :; }
host_state() { echo sessions=; }
host_cleanup() { :; }
host_coredumps() { echo '[]'; }
run_remote() {
    local out=vsession-out/$2
    echo "$2" >"$1"
    mkdir -p vsession-out
    [[ $2 == perf-2 && $FAULT == absent ]] && return 0
    cp -R "$HOME/run" "$out" || return 1
    local recorded=fusion
    if grep -qsx 'PF_ARM=stock' seed/pf-perf.env; then recorded=stock; fi
    if [[ $2 == perf-2 && $FAULT == wrong-arm ]]; then
        if [[ $recorded == stock ]]; then recorded=fusion; else recorded=stock; fi
    fi
    echo "arm=$recorded kwin=2" >"$out/arm.txt"
    if [[ $recorded == fusion ]]; then echo 'fusion-config rc=0' >"$out/fusion-config.log"; fi
    if [[ $2 == perf-3 && $FAULT == nonfinite ]]; then
        sed -i '1s/"Pss": 1024/"Pss": NaN/' "$out/stats.jsonl"
    fi
    printf 'scenario rc=0\nsession rc=0\n' >"$out/scenario.log"
    if [[ $2 == perf-2 ]]; then
        case $FAULT in
            remote) return 1 ;;
            failed-setup) echo 'fusion-config rc=9' >"$out/fusion-config.log" ;;
            missing-setup) rm "$out/fusion-config.log" ;;
            conflicting-setup) printf 'fusion-config rc=9\nfusion-config rc=0\n' >"$out/fusion-config.log" ;;
            scenario) echo 'scenario rc=1' >>"$out/scenario.log" ;;
            timeout) printf 'scenario rc=0\nsession rc=124\n' >"$out/scenario.log" ;;
            partial) echo 'scenario rc=0' >"$out/scenario.log" ;;
            unusable) : >"$out/marks.jsonl" ;;
            truncated) sed -i '/"label": "end"/,$d' "$out/stats.jsonl" ;;
            frames) : >"$out/kwin perf statistics Virtual-0.csv" ;;
            windows) : >"$out/dbusmon.log" ;;
            noisy) sed -i 's/^{/{"others": ["busy"], /' "$out/stats.jsonl" ;;
            extra) mkdir -p results/runs/unrequested ;;
        esac
    fi
    return 0
}
''')
        credentials = {}
        if unprivileged and os.geteuid() == 0:
            # Root in the build container can search mode-000 directories.
            user = pwd.getpwnam('nobody')
            credentials = dict(user=user.pw_uid, group=user.pw_gid, extra_groups=[])
            self.root.chmod(0o711)
            for name in ('work dir', 'work dir/results', 'references'):
                os.chown(self.root / name, user.pw_uid, user.pw_gid)
        return subprocess.run(
            ['bash', str(perf / 'run.sh'), '--stage', 'stage', '--work', 'work dir',
             '--label', 'fixture', '--runs', '3', '--arm', arm, '--baseline', str(target), *args],
            cwd=self.root, env={'HOME': str(self.root), 'FAULT': fault, 'PATH': '/usr/bin:/bin'},
            capture_output=True, text=True, check=False, timeout=10, umask=umask, **credentials)

    def test_driver_requires_every_session_on_both_arms(self):
        baseline = self.root / 'reference.json'
        for arm in ('fusion', 'stock'):
            for fault in ('absent', 'remote', 'scenario', 'timeout', 'partial', 'wrong-arm',
                          'unusable', 'truncated', 'frames', 'windows'):
                with self.subTest(arm=arm, fault=fault):
                    baseline.write_text('previous')
                    result = self.driver(fault, '--save-baseline', arm=arm, target=baseline)
                    self.assertNotEqual(result.returncode, 0, result.stdout + result.stderr)
                    self.assertEqual(baseline.read_text(), 'previous')
                    evidence = self.root / 'work dir/results'
                    self.assertTrue((evidence / 'remote-2.log').exists())
                    self.assertTrue((evidence / 'runs/perf-3/scenario.log').exists())
                    if fault != 'absent':
                        self.assertTrue((evidence / 'runs/perf-2/scenario.log').exists())

    def test_driver_requires_successful_fusion_setup(self):
        baseline = self.root / 'reference.json'
        for fault in ('failed-setup', 'missing-setup', 'conflicting-setup'):
            with self.subTest(fault=fault):
                baseline.write_text('previous')
                result = self.driver(fault, '--save-baseline')
                self.assertEqual(result.returncode, 3, result.stderr)
                self.assertEqual(baseline.read_text(), 'previous')
                self.assertIn('perf-2', result.stderr)
                self.assertTrue((self.root / 'work dir/results/runs/perf-3/scenario.log').exists())

    def test_scenario_returns_setup_failure_before_starting_shell(self):
        device = self.root / 'pf-tools/device'
        device.mkdir(parents=True)
        (device / 'fusion-config.sh').write_text('exit 9\n')
        result = subprocess.run(
            ['bash', '-c', 'kquitapp6() { exit 77; }; source "$1"', '_', PERF / 'scen-perf.sh'],
            env={'HOME': str(self.root), 'OUT': str(self.root), 'PATH': '/usr/bin:/bin'},
            capture_output=True, text=True, timeout=5)
        self.assertEqual(result.returncode, 9, result.stdout)
        self.assertEqual((self.root / 'fusion-config.log').read_text(), 'fusion-config rc=9\n')

    def test_driver_preserves_baseline_on_gate_failure(self):
        baseline = self.root / 'reference.json'
        for fault, options in [('unusable', []), ('none', ['--strict-budget'])]:
            with self.subTest(fault=fault):
                baseline.write_text('previous')
                result = self.driver(fault, '--save-baseline', *options, target=baseline)
                self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
                self.assertEqual(baseline.read_text(), 'previous')

    def test_driver_publishes_only_requested_runs_atomically(self):
        baseline = self.root / 'reference.json'
        baseline.write_text('previous')
        with baseline.open() as old:
            result = self.driver('extra', '--save-baseline')
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            self.assertEqual(old.read(), 'previous')
        self.assertEqual(json.loads(baseline.read_text())['runs'], 3)
        result = self.driver('none')
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        result = self.driver('none', '--strict-budget', arm='stock')
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        evidence = self.root / 'work dir/results'
        self.assertFalse((evidence / 'result.json').exists())
        self.assertEqual([json.loads(line)['arm'] for line in (evidence / 'ab-runs.jsonl').read_text().splitlines()],
                         ['stock'] * 3)

    def test_driver_preserves_existing_baseline_mode(self):
        target = self.root / 'reference.json'
        for mode, mask in ((0o644, 0o077), (0o640, 0o022), (0o600, 0o022)):
            with self.subTest(mode=oct(mode), mask=oct(mask)):
                target.write_text('previous')
                target.chmod(mode)
                result = self.driver('none', '--save-baseline', umask=mask)
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertEqual(json.loads(target.read_text())['runs'], 3)
                self.assertEqual(target.stat().st_mode & 0o7777, mode)

    def test_driver_creates_baseline_with_caller_umask(self):
        for mask, mode in ((0o022, 0o644), (0o027, 0o640), (0o077, 0o600)):
            with self.subTest(mask=oct(mask)):
                target = self.root / f'new-{mask}.json'
                result = self.driver('none', '--save-baseline', target=target, umask=mask)
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertEqual(target.stat().st_mode & 0o7777, mode)
                self.assertEqual((self.root / 'work dir/results/result.json').stat().st_mode & 0o7777, mode)

    def test_driver_updates_relative_symlink_target_atomically(self):
        directory = self.root / 'references'
        directory.mkdir()
        target = directory / 'saved.json'
        target.write_text('previous')
        target.chmod(0o640)
        link = self.root / 'reference.json'
        link.symlink_to('references/../references/current')
        (directory / 'current').symlink_to('saved.json')
        with target.open() as old:
            result = self.driver('none', '--save-baseline', umask=0o077)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(old.read(), 'previous')
        self.assertTrue(link.is_symlink())
        self.assertEqual(link.readlink(), Path('references/../references/current'))
        self.assertEqual((directory / 'current').readlink(), Path('saved.json'))
        self.assertEqual(json.loads(target.read_text())['runs'], 3)
        self.assertEqual(target.stat().st_mode & 0o7777, 0o640)

    def test_driver_rejects_symlink_crossing_disposable_tree_before_cleanup(self):
        work = self.root / 'work dir'
        evidence = work / 'results/previous'
        for tree in ('results', 'seed', 'vsession-out'):
            for direction in ('inside', 'outside', 'through'):
                with self.subTest(tree=tree, direction=direction):
                    evidence.parent.mkdir(parents=True, exist_ok=True)
                    evidence.write_text('evidence')
                    inside = work / tree / direction
                    inside.parent.mkdir(exist_ok=True)
                    outside = self.root / f'{tree}-{direction}'
                    link, target = (outside, inside) if direction == 'outside' else (inside, outside)
                    target.write_text('previous')
                    link.symlink_to(target)
                    entry = link
                    if direction == 'through':
                        entry = self.root / f'via-{tree}'
                        entry.symlink_to(link.relative_to(self.root))
                    result = self.driver('none', '--save-baseline', target=entry)
                    self.assertEqual(result.returncode, 2, result.stderr)
                    self.assertEqual(evidence.read_text(), 'evidence')
                    self.assertTrue(entry.is_symlink())
                    self.assertEqual(link.readlink(), target)
                    self.assertEqual(target.read_text(), 'previous')

    def test_driver_rejects_symlink_loop_before_cleanup(self):
        evidence = self.root / 'work dir/results/previous'
        evidence.parent.mkdir(parents=True)
        evidence.write_text('evidence')
        (self.root / 'reference.json').symlink_to('next')
        (self.root / 'next').symlink_to('reference.json')
        result = self.driver('none', '--save-baseline')
        self.assertEqual(result.returncode, 2, result.stderr)
        self.assertEqual(evidence.read_text(), 'evidence')
        self.assertEqual((self.root / 'reference.json').readlink(), Path('next'))

    def test_driver_rejects_symlink_with_missing_parent_before_cleanup(self):
        evidence = self.root / 'work dir/results/previous'
        evidence.parent.mkdir(parents=True)
        evidence.write_text('evidence')
        target = self.root / 'saved.json'
        target.write_text('previous')
        link = self.root / 'reference.json'
        link.symlink_to('absent/../saved.json')
        result = self.driver('none', '--save-baseline')
        self.assertEqual(result.returncode, 2, result.stderr)
        self.assertEqual(link.readlink(), Path('absent/../saved.json'))
        self.assertEqual(target.read_text(), 'previous')
        self.assertEqual(evidence.read_text(), 'evidence')

    def test_driver_requires_search_permission_before_symlink_parent_traversal(self):
        evidence = self.root / 'work dir/results/previous'
        evidence.parent.mkdir(parents=True)
        evidence.write_text('evidence')
        closed = self.root / 'references/closed'
        closed.mkdir(parents=True)
        closed.chmod(0)
        self.addCleanup(closed.chmod, 0o700)
        saved = closed.parent / 'saved.json'
        saved.write_text('previous')
        link = self.root / 'reference.json'
        for dest in ('references/closed/../saved.json', 'references/closed/./../saved.json'):
            with self.subTest(dest=dest):
                link.unlink(missing_ok=True)
                link.symlink_to(dest)
                result = self.driver('none', '--save-baseline', unprivileged=True)
                self.assertEqual(result.returncode, 2, result.stderr)
                self.assertIn('closed', result.stderr)
                self.assertEqual(os.readlink(link), dest)
                self.assertEqual(saved.read_text(), 'previous')
                self.assertEqual(evidence.read_text(), 'evidence')
        closed.chmod(0o111)
        result = self.driver('none', '--save-baseline', unprivileged=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(json.loads(saved.read_text())['runs'], 3)

    def production_budget(self):
        self.budget = PERF / 'budget.json'
        with (self.run / 'dbusmon.log').open('a') as log:
            log.write('PFPERF winmon loaded 1000000 geometry\n')
        stats = self.run / 'stats.jsonl'
        last = json.loads(stats.read_text().splitlines()[-1])
        with stats.open('a') as snapshots:
            for i in range(2):
                snapshots.write(json.dumps(dict(last, label=f'idlec{i}', mono=61 + i)) + '\n')

    def test_driver_rejects_nonfinite_third_sample_despite_finite_summary(self):
        self.production_budget()
        baseline = self.root / 'reference.json'
        baseline.write_text('previous')
        result = self.driver('nonfinite', '--save-baseline')
        self.assertNotEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn('nonfinite pss_plasmashell_settled in perf-3', result.stderr)
        self.assertEqual(baseline.read_text(), 'previous')

    def test_production_budget_allows_unavailable_drm_unless_requested(self):
        self.production_budget()
        baseline = self.root / 'reference.json'
        result = self.driver('none', '--save-baseline')
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        previous = baseline.read_bytes()
        metrics = json.loads(previous)['metrics']
        for key in ('idle_gpu_plasmashell', 'gem_plasmashell_settled', 'kwin_gpu_launcher_ms_per_frame'):
            self.assertIsNone(metrics[key])
        result = self.driver('none', '--save-baseline', '--kwin-gpu')
        self.assertNotEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(baseline.read_bytes(), previous)
        stats = self.run / 'stats.jsonl'
        stats.write_text(stats.read_text().replace('"pid": 2', '"pid": 2, "gpu_ns": 0'))
        result = self.driver('none', '--save-baseline', '--kwin-gpu')
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(json.loads(baseline.read_text())['metrics']['kwin_gpu_launcher_ms_per_frame']['median'], 0)

    def test_driver_reports_publication_failure(self):
        directory = self.root / 'destination'
        directory.mkdir()
        result = self.driver('none', '--save-baseline', target=directory)
        self.assertNotEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(list(directory.iterdir()), [])

    def test_driver_keeps_noisy_result_out_of_baseline(self):
        baseline = self.root / 'reference.json'
        baseline.write_text('previous')
        result = self.driver('noisy', '--save-baseline', target=baseline)
        self.assertNotEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(baseline.read_text(), 'previous')
        self.assertTrue((self.root / 'work dir/results/result.json').exists())

    def test_driver_rejects_missing_measurement_even_without_comparison(self):
        budget = json.loads(self.budget.read_text())
        budget['metrics']['idle_fps_covered'] = budget['metrics']['launcher_settled_ms']
        self.budget.write_text(json.dumps(budget))
        baseline = self.root / 'reference.json'
        baseline.write_text('previous')
        result = self.driver('none', '--save-baseline', target=baseline)
        self.assertNotEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(baseline.read_text(), 'previous')

    def test_driver_rejects_baseline_inside_disposable_results(self):
        baseline = self.root / 'work dir/results/reference.json'
        baseline.parent.mkdir(parents=True)
        baseline.write_text('previous')
        result = self.driver('none', '--save-baseline', '--strict-budget', target=baseline)
        self.assertNotEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(baseline.read_text(), 'previous')

    def test_analyzer_selects_card_and_post_mapping_composition(self):
        result = analyze_ab.analyze(str(self.run))
        for value in result['launcher_first_frame_ms']:
            self.assertAlmostEqual(value, 150)
        self.assertEqual(result['launcher_timing_contract'], CONTRACT)

    def test_partial_opening_cannot_be_hidden_by_median(self):
        path = self.run / 'dbusmon.log'
        path.write_text('\n'.join(line for line in path.read_text().splitlines()
                                  if '"id": "launcher2"' not in line))
        result = self.gate('--baseline', '')
        self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
        self.assertIn('MISSING', result.stdout)

    def test_legacy_baseline_is_rejected_even_if_its_values_match(self):
        baseline = self.root / 'old.json'
        baseline.write_text(json.dumps({'geometry': 'test', 'metrics': {
            'launcher_first_frame_ms': {'median': 150, 'min': 150, 'max': 150}}}))
        result = self.gate('--baseline', str(baseline))
        self.assertEqual(result.returncode, 6, result.stdout + result.stderr)
        self.assertIn('incompatible launcher timing', result.stdout)

    def test_one_invalid_run_cannot_be_hidden_by_other_runs(self):
        invalid = self.root / 'invalid'
        shutil.copytree(self.run, invalid)
        (invalid / 'dbusmon.log').write_text('')
        result = self.gate('--baseline', '', extra_runs=(invalid,))
        self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
        self.assertIn('launcher1 INVALID', result.stdout)

    def test_missing_input_marker_cannot_drop_a_requested_run(self):
        invalid = self.root / 'missing-marker'
        shutil.copytree(self.run, invalid)
        path = invalid / 'marks.jsonl'
        path.write_text('\n'.join(line for line in path.read_text().splitlines()
                                  if json.loads(line)['mark'] != 'launcher2'))
        saved = self.root / 'incomplete.json'
        result = self.gate('--baseline', '', '--save', str(saved), extra_runs=(invalid,))
        self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
        self.assertIn('unusable', result.stdout + result.stderr)
        self.assertFalse(saved.exists())

    def test_ab_cli_does_not_average_partial_or_missing_openings(self):
        for missing in ('second', 'all'):
            with self.subTest(missing=missing):
                invalid = self.root / ('ab-' + missing)
                shutil.copytree(self.run, invalid)
                path = invalid / 'dbusmon.log'
                path.write_text('' if missing == 'all' else '\n'.join(
                    line for line in path.read_text().splitlines() if '"id": "launcher2"' not in line))
                result = subprocess.run([sys.executable, str(PERF / 'analyze_ab.py'),
                                         str(self.run), str(invalid)], cwd=self.root,
                                        text=True, capture_output=True, check=False)
                self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
                for line in result.stdout.splitlines():
                    if line.startswith('| launcher: key->'):
                        self.assertIn('INVALID', line)
                self.assertIn('incomplete launcher timing', result.stdout)

    def test_ab_cli_accepts_complete_runs(self):
        result = subprocess.run([sys.executable, str(PERF / 'analyze_ab.py'), str(self.run)],
                                cwd=self.root, text=True, capture_output=True, check=False)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertNotIn('INVALID', result.stdout)

    def test_ab_cli_preserves_fractional_late_frame_counts(self):
        late = self.root / 'late'
        shutil.copytree(self.run, late)
        path = late / 'kwin perf statistics Virtual-0.csv'
        lines = path.read_text().splitlines()
        # Make exactly one frame late in each overview opening of the second run.
        first_frames = {46_050_000_000, 50_050_000_000, 54_050_000_000}
        for i in range(1, len(lines)):
            fields = lines[i].split(',')
            if int(fields[1]) in first_frames:
                fields[3] = str(int(fields[0]) + 1000)
                lines[i] = ','.join(fields)
        path.write_text('\n'.join(lines) + '\n')
        result = subprocess.run([sys.executable, str(PERF / 'analyze_ab.py'),
                                 str(self.run), str(late)], cwd=self.root,
                                text=True, capture_output=True, check=False)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn('| overview: late frames (median) | 0.5 (0..1) |', result.stdout)

    def test_ab_cli_preserves_rare_late_frame_counts(self):
        runs = []
        for index in range(21):
            run = self.root / f'sample-{index}'
            shutil.copytree(self.run, run)
            runs.append(run)
        path = runs[-1] / 'kwin perf statistics Virtual-0.csv'
        lines = path.read_text().splitlines()
        first_frames = {46_050_000_000, 50_050_000_000, 54_050_000_000}
        for index in range(1, len(lines)):
            fields = lines[index].split(',')
            if int(fields[1]) in first_frames:
                fields[3] = str(int(fields[0]) + 1000)
                lines[index] = ','.join(fields)
        path.write_text('\n'.join(lines) + '\n')
        result = subprocess.run([sys.executable, str(PERF / 'analyze_ab.py'), *map(str, runs)],
                                cwd=self.root, text=True, capture_output=True, check=False)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        row = next(line for line in result.stdout.splitlines()
                   if line.startswith('| overview: late frames (median) |'))
        mean = row.split('|')[2].strip().split()[0]
        self.assertAlmostEqual(float(mean), 1 / 21)
        self.assertIn('(0..1)', row)

    def test_ab_cli_keeps_memory_and_latency_precision(self):
        path = self.run / 'stats.jsonl'
        samples = [json.loads(line) for line in path.read_text().splitlines()]
        for sample in samples:
            for process in sample['procs']:
                if process['comm'] == 'plasmashell':
                    process['VmRSS'] = 12641
        path.write_text(''.join(json.dumps(sample) + '\n' for sample in samples))
        path = self.run / 'marks.jsonl'
        marks = [json.loads(line) for line in path.read_text().splitlines()]
        for mark in marks:
            if mark['mark'] in ('qs1', 'qs2', 'qs3'):
                mark['epoch'] += 0.0276544
        path.write_text(''.join(json.dumps(mark) + '\n' for mark in marks))
        result = subprocess.run([sys.executable, str(PERF / 'analyze_ab.py'), str(self.run)],
                                cwd=self.root, text=True, capture_output=True, check=False)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        for label in ('plasmashell RSS after settle, MiB', 'quick settings: click->window mapped ms'):
            with self.subTest(label=label):
                self.assertIn(f'| {label} | 12 (12..12) |', result.stdout)

    def test_unknown_contract_is_rejected_without_overwriting_saved_output(self):
        baseline = self.root / 'baseline.json'
        baseline.write_text(json.dumps({'geometry': 'test', 'launcher_timing_contract': 'future'}))
        saved = self.root / 'saved.json'
        saved.write_text('preserve existing result')
        result = self.gate('--baseline', str(baseline), '--save', str(saved))
        self.assertEqual(result.returncode, 6, result.stdout + result.stderr)
        self.assertEqual(saved.read_text(), 'preserve existing result')

    def test_save_records_contract_and_first_cached_diagnostics(self):
        saved = self.root / 'result.json'
        result = self.gate('--baseline', '', '--save', str(saved))
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        data = json.loads(saved.read_text())
        self.assertEqual(data['launcher_timing_contract'], CONTRACT)
        diagnostics = data['per_run'][0]['noise']['launcher_timing']
        self.assertAlmostEqual(diagnostics['first_open_ms'], 150)
        self.assertAlmostEqual(diagnostics['cached_median_ms'], 150)
        self.assertEqual(len(diagnostics['openings']), 3)
        compared = self.gate('--baseline', str(saved))
        self.assertEqual(compared.returncode, 0, compared.stdout + compared.stderr)
        self.assertIn('same', compared.stdout)

    def test_budget_still_fails_above_fifty_ms(self):
        result = self.gate('--baseline', '', '--strict-budget')
        self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
        self.assertIn('FAIL', result.stdout)


if __name__ == '__main__':
    unittest.main()
