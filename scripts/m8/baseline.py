#!/usr/bin/env python3
"""Check the reviewed M8 discovery and offline results; run from the repository root."""
import argparse
import glob
import json
from pathlib import Path
import re
import subprocess
import sys

INVENTORY = Path('scripts/m8/inventory.json')
DISCOVER = '''(local d (require :verification.machines.discovery))
(local (s dynamic) (d.classify))
(each [_ p (ipairs s)] (print (.. "suite " p)))
(each [_ p (ipairs dynamic)] (print (.. "dynamic " p)))
'''
# Each pattern must match one complete output line, including its success status.
RESULTS = {
    'Busted': r'75 successes / 0 failures / 0 errors / 0 pending : [0-9.]+ seconds',
    **{f'{b} fixtures': rf'ok   fixtures \[{b}\]: 103 passed, 0 failed, 0 pending; 103 cases \(78 in the Quint domain\): .+' for b in ('compiled', 'interpreter')},
    **{f'{b} corrupted expectation': rf'ok   negative control \[{b}\]: corrupted expectation fails at post\.a' for b in ('compiled', 'interpreter')},
    **{f'{b} steering mutant': rf'ok   negative control \[{b}\]: turn mutant \(.+\) caught by steering/steered-execute-forgives-refusal, steering/steered-poll-forgives-refusal, steering/steered-refusal-counts-from-zero' for b in ('compiled', 'interpreter')},
    'emitter control': r'ok   negative control: emitter <= emitted as < is reported by the differential at enabled\[1\], .+',
    'shared mutant control': r'ok   negative control: turn mutant \(.+\) is invisible to the differential; the fixtures catch it above',
    'fixture summary': r'machine fixtures: 0 failed',
    'consumer after uninstall': r'consumer-test: ok: standalone Lua still runs after uninstall',
    'consumer failed build': r'consumer-test: ok: failed compilation preserves the previous plain Lua module',
    'offline verifier': r'verifier-test: --offline passed',
    'queens count': r'8\t2057\tprefixes\t92\tsolutions',
    'commit count': r'56\tprotocol states, prepared participants wait for coordinator',
    'klotski count': r'24074\tboards discovered, shortest solution\t116',
    'paxos count': r'3921\tstates\t169\tvote and choice projections',
    'singleton split': r'original singleton: 44088 discovered, 27955 examined, split at 14, drained at 15, [0-9.]+s CPU',
    'pair split': r'original pair: 32461 discovered, 20318 examined, split at 11, drained at 12, [0-9.]+s CPU',
    'corrected r=2': r'corrected r=2: 2577 states, 12224 edges, 72156 queries, max shortest repair 10, [0-9.]+s CPU',
    'corrected r=3': r'corrected r=3: 17851 states, 103210 edges, 714040 queries, max shortest repair 13, [0-9.]+s CPU',
    **{f'{name} example': rf'{name} [0-9.]+s CPU' for name in ('queens', 'commit', 'klotski', 'paxos', 'chord')},
}

def model_discovery():
    result = subprocess.run(['fennel', '-'], input=DISCOVER, text=True, capture_output=True)
    if result.returncode:
        raise RuntimeError('model discovery failed: ' + result.stderr.strip())
    found = {'suite': [], 'dynamic': []}
    for line in result.stdout.splitlines():
        kind, sep, path = line.partition(' ')
        if not sep or kind not in found or not path:
            raise RuntimeError(f'unexpected model discovery output: {line!r}')
        found[kind].append(path)
    return found

def validate(inventory, output, models):
    errors = []
    for name, group in inventory['discovery'].items():
        if name == 'models':
            for kind, key in [('suite', 'files'), ('dynamic', 'dynamic')]:
                actual = models[kind]
                expected = group[key]
                if len(actual) != len(set(actual)) or set(actual) != set(expected):
                    errors.append(f'model {kind}: expected {sorted(expected)}, got {sorted(actual)}')
            continue
        actual = {p for pattern in group['patterns'] for p in glob.glob(pattern, recursive=True)}
        expected = set(group['files'])
        if actual != expected:
            errors.append(f'{name}: missing {sorted(expected - actual)}; added {sorted(actual - expected)}')
    lines = output.splitlines()
    for name, pattern in RESULTS.items():
        count = sum(bool(re.fullmatch(pattern, line)) for line in lines)
        if count != 1:
            errors.append(f'{name}: expected one successful result, found {count}')
    return errors

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--log', help='validate output from a successful make check instead of running it')
    parser.add_argument('--self-test', action='store_true', help='exercise missing, skipped, miscounted and unexpectedly passing controls')
    args = parser.parse_args()
    inventory = json.loads(INVENTORY.read_text())
    try:
        models = model_discovery()
    except (OSError, RuntimeError) as exc:
        print(exc, file=sys.stderr)
        return 1
    if args.log:
        output = Path(args.log).read_text()
        print('Checking supplied log; caller must confirm make check exited successfully.')
    else:
        result = subprocess.run(['make', 'check'], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
        output = result.stdout
        if not args.self_test:
            print(output, end='')
        if result.returncode:
            print(f'make check exited {result.returncode}', file=sys.stderr)
            return 1
    errors = validate(inventory, output, models)
    if errors:
        print('\n'.join(errors), file=sys.stderr)
        return 1
    if args.self_test:
        missing = {**models, 'suite': models['suite'][:-1]}
        variants = [
            ('missing model suite', output, missing),
            ('missing example', re.sub(r'^chord [0-9.]+s CPU$', '', output, flags=re.M), models),
            ('skipped Busted', re.sub(r'^75 successes.*$', 'Busted skipped', output, flags=re.M), models),
            ('miscounted Busted', output.replace('75 successes /', '175 successes /'), models),
            ('unexpectedly passing control', output.replace('corrupted expectation fails at post.a', 'corrupted expectation passes'), models),
        ]
        for name, mutated, selected in variants:
            if not validate(inventory, mutated, selected):
                print(f'self-test failed to reject {name}', file=sys.stderr)
                return 1
        print('baseline self-test: missing, skipped, miscounted and unexpectedly passing results rejected')
    print('M8 offline baseline: discovery, outcomes and independent controls match 433a58d')
    print('SKIPPED: solver, optional hosts and proofs; run the separate commands in docs/m8-baseline.md')
    return 0

if __name__ == '__main__':
    sys.exit(main())
