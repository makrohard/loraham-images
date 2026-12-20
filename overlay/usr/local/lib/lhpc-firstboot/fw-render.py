#!/usr/bin/env python3
"""First boot's firewall renderer, run as root with `python3 -I -B`; argument = the operator's user id.

stdin = the apply script the operator's `lhpc firewall --script` printed. It is read as DATA: only its
candidate block (the firewall rules, JSON) is taken, checked with LHPC's own validator and rendered
again with LHPC's own `render_apply_script` from the root-owned copy next to this file (lhpc_fw/,
copied at image build from the verified LHPC commit). Prints the apply script root then runs, so root
never runs a file the operator account can change. The script lets the user id it is given ask the firewall
for changes: LHPC runs as the operator, so it is theirs, not root's. Exit 1 with the reason on stderr on any problem.
"""
import json
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from lhpc_fw import firewall as fw  # noqa: E402

START = "<<'LHPC_EOF_CANDIDATE'"
END = "LHPC_EOF_CANDIDATE"
MAX_INPUT = 1 << 20


def candidate_text(printed: str) -> str:
    lines = printed.splitlines()
    start = next((n for n, line in enumerate(lines) if line.endswith(START)), None)
    if start is None or END not in lines[start + 1:]:
        raise ValueError("no candidate block in the lhpc output")
    return "\n".join(lines[start + 1:lines.index(END, start + 1)])


def main() -> int:
    printed = sys.stdin.read(MAX_INPUT + 1)
    if len(printed) > MAX_INPUT:
        print("fw-render: lhpc output over 1 MiB", file=sys.stderr)
        return 1
    try:
        cand = json.loads(candidate_text(printed))
    except ValueError as exc:
        print(f"fw-render: {exc}", file=sys.stderr)
        return 1
    errors = fw.validate_candidate(cand)
    if errors:
        print("fw-render: " + "; ".join(errors), file=sys.stderr)
        return 1
    # Re-serialised: the only operator text in the script is this one JSON line (no raw newline).
    sys.stdout.write(fw.render_apply_script(json.dumps(cand, sort_keys=True), uid=int(sys.argv[1])))
    return 0


if __name__ == "__main__":
    sys.exit(main())
