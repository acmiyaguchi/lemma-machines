#!/usr/bin/env python3
"""Check the reviewed M8 discovery and offline results; run from the repository root."""
import argparse
import glob
import json
from pathlib import Path
import subprocess
import sys

INVENTORY = Path('scripts/m8/inventory.json')
MARKERS = [
    '75 successes / 0 failures / 0 errors / 0 pending',
    *[f'fixtures [{b}]: 103 passed, 0 failed, 0 pending; 103 cases (78 in the Quint domain)' for b in ('compiled', 'interpreter')],
    *[f'negative control [{b}]: corrupted expectation fails at post.a' for b in ('compiled', 'interpreter')],
    *[f'negative control [{b}]: turn mutant' for b in ('compiled', 'interpreter')],
    'negative control: emitter <= emitted as < is reported by the differential',
    'is invisible to the differential; the fixtures catch it above',
    'machine fixtures: 0 failed', 'consumer-test: ok: standalone Lua still runs after uninstall',
    'consumer-test: ok: failed compilation preserves the previous plain Lua module',
    'verifier-test: --offline passed',
    '8\t2057\tprefixes\t92\tsolutions',
    '56\tprotocol states', '24074\tboards discovered, shortest solution\t116',
    '3921\tstates\t169\tvote and choice projections',
    'original singleton: 44088 discovered, 27955 examined, split at 14, drained at 15',
    'original pair: 32461 discovered, 20318 examined, split at 11, drained at 12',
    'corrected r=2: 2577 states', 'corrected r=3: 17851 states',
    *[f'{name} ' for name in ('queens', 'commit', 'klotski', 'paxos', 'chord')],
]

def validate(inventory, output):
    errors = []
    for name, group in inventory['discovery'].items():
        actual = {p for pattern in group['patterns'] for p in glob.glob(pattern, recursive=True)}
        actual.difference_update(group.get('exclude', []))
        expected = set(group['files'])
        if actual != expected:
            errors.append(f'{name}: missing {sorted(expected - actual)}; added {sorted(actual - expected)}')
    for marker in MARKERS:
        if marker not in output:
            errors.append(f'missing result or control: {marker}')
    return errors

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--log', help='validate output from a successful make check instead of running it')
    parser.add_argument('--self-test', action='store_true', help='exercise missing-suite and unexpected-control failures')
    args = parser.parse_args()
    inventory = json.loads(INVENTORY.read_text())
    if args.self_test:
        valid = '\n'.join(MARKERS)
        assert not validate(inventory, valid)
        altered = json.loads(json.dumps(inventory))
        altered['discovery']['models']['files'].append('missing-suite/machine.fnl')
        assert any('missing-suite' in e for e in validate(altered, valid))
        assert any('corrupted expectation' in e for e in validate(inventory, valid.replace(MARKERS[3], 'control unexpectedly passed')))
        print('baseline self-test: missing suite and unexpectedly passing control rejected')
        return 0
    if args.log:
        output = Path(args.log).read_text()
        print('Checking supplied log; caller must confirm make check exited successfully.')
    else:
        result = subprocess.run(['make', 'check'], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
        output = result.stdout
        print(output, end='')
        if result.returncode:
            print(f'make check exited {result.returncode}', file=sys.stderr)
            return 1
    errors = validate(inventory, output)
    if errors:
        print('\n'.join(errors), file=sys.stderr)
        return 1
    print('M8 offline baseline: discovery, outcomes and independent controls match 433a58d')
    print('SKIPPED: solver, optional hosts and proofs; run the separate commands in docs/m8-baseline.md')
    return 0

if __name__ == '__main__':
    sys.exit(main())
