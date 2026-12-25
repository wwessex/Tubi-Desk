"""Compare MTP discovery and TRX results with the VSTest test inventory."""

import argparse
from collections import Counter
import json
from pathlib import Path
import xml.etree.ElementTree as ET


BASELINE = Path(__file__).resolve().parents[1] / "tests" / "vstest-parity-baseline.json"
OUTCOMES = {"Passed": "passed", "NotExecuted": "skipped", "Skipped": "skipped"}


def require_match(expected, actual, description):
    if expected == actual:
        return
    for label, differences in (("Missing", expected - actual), ("Unexpected", actual - expected)):
        for name, count in sorted(differences.items()):
            print(f"{label} ({count}): {name!r}")
    raise SystemExit(f"{description} differs.")


def verify(suite, discovery, trx):
    baseline = json.loads(BASELINE.read_text(encoding="utf-8"))
    prefix = suite + "."
    expected = Counter({
        (prefix + method, outcome): count
        for method, outcomes in baseline["suites"][suite].items()
        for outcome, count in outcomes.items()
    })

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
        # VSTest and MTP truncate or escape some theory arguments differently.
        method = name.partition("(")[0]
        outcomes[method, OUTCOMES.get(outcome, outcome)] += 1

    require_match(discovered, executed, f"{suite} discovery and TRX")
    require_match(expected, outcomes, f"{suite} TRX and VSTest baseline")
    print(f"{suite}: {sum(executed.values())} discovered cases and outcomes match.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("suite")
    parser.add_argument("discovery", type=Path)
    parser.add_argument("trx", type=Path)
    args = parser.parse_args()
    verify(args.suite, args.discovery, args.trx)
