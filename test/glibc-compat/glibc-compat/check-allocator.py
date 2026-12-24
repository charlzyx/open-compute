"""Verify a system-malloc workerd binary does not reference tcmalloc symbols."""
import json
from pathlib import Path
import subprocess
import sys


def main():
    binary = Path(sys.argv[1])
    output = subprocess.check_output(['nm', '-D', '--defined-only', str(binary)], text=True)
    matches = [line for line in output.splitlines() if 'tcmalloc' in line.lower()]
    report = {'binary': binary.name, 'tcmallocDynamicSymbols': matches, 'passed': not matches}
    print(json.dumps(report, indent=2))
    raise SystemExit(0 if report['passed'] else 1)


if __name__ == '__main__':
    main()
