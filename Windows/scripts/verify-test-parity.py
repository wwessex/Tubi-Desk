"""Check individual test cases against the baseline and between Windows runners."""

import argparse
from collections import Counter
import json
from pathlib import Path
import sys
import xml.etree.ElementTree as ET


BASELINE = Path(__file__).resolve().parents[1] / "tests" / "test-parity-baseline.json"
OUTCOMES = {"Passed": "passed", "NotExecuted": "skipped", "Skipped": "skipped"}


def require_match(expected, actual, description):
    if expected == actual:
        return
    for label, differences in (("Missing", expected - actual), ("Unexpected", actual - expected)):
        for name, count in sorted(differences.items()):
            print(f"{label} ({count}): {name!r}", file=sys.stderr)
    raise SystemExit(f"Mismatch between {description}.")


def read_results(suite, discovery, trx):
    prefix = suite + "."
    # A theory argument can itself contain Unicode line separators.
    discovered = Counter(
        name for line in discovery.read_text(encoding="utf-8-sig").split("\n")
        if (name := line.strip()).startswith(prefix)
    )
    executed = Counter()
    outcomes = Counter()
    for result in ET.parse(trx).findall("./{*}Results/{*}UnitTestResult"):
        name = result.attrib["testName"]
        outcome = result.attrib["outcome"]
        executed[name] += 1
        outcomes[name, OUTCOMES.get(outcome, outcome)] += 1

    require_match(discovered, executed, f"{suite} discovery and TRX in {trx.parent}")
    return outcomes


def verify(suite, discovery, trx, compare_with=None):
    baseline = json.loads(BASELINE.read_text(encoding="utf-8"))
    expected = Counter(
        (f"{suite}.{case}", outcome)
        for case, outcome in baseline["suites"][suite].items()
    )
    outcomes = read_results(suite, discovery, trx)
    if compare_with is not None:
        other = read_results(suite, compare_with / "discovery.txt", compare_with / "tests.trx")
        require_match(outcomes, other, f"{suite} x64 and ARM64 reports")
    require_match(expected, outcomes, f"{suite} TRX and full case baseline")
    print(f"{suite}: {sum(outcomes.values())} case identities and outcomes match.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("suite")
    parser.add_argument("discovery", type=Path)
    parser.add_argument("trx", type=Path)
    parser.add_argument("--compare-with", type=Path, help="directory of reports from the other Windows architecture")
    args = parser.parse_args()
    verify(args.suite, args.discovery, args.trx, args.compare_with)
