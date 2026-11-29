#!/usr/bin/env python3
"""Census guard: every branch on a variant or platform config key in builder/, overlay/ and .github/workflows/ is
a reviewed one.

A gate is a branch on a config key (or an alias of one, below). It does not see a runtime probe of the machine
(`command -v`, /sys, uname). The keys are not listed by hand; they are generated:
  - every key a variant env sets (config/<variant>.env, the files that set VARIANT=), and
  - every key a platform case arm sets (`pi) ARCH=arm64 ... PTABLE=mbr ;;` in platform_load).
Per file, a name whose value is a key's value is that key too (an alias): a shell value whose every `$name` is a
key (`EXPOSE="$(ov EXPOSE_SCOPE "${EXPOSE_SCOPE:-none}")"`, `local p="${1:-${PLATFORM:-pi}}"`), a workflow value
`${{ ... }}` naming a key (`v="${{ github.event.inputs.variant }}"`), a Python environ read of a key
(`variant = os.environ.get("VARIANT", "?")`), any value that is itself a gate (`desktop = variant == "desktop"`),
and a one-line shell function whose body is a gate (`is_headless() { [ -z "${BOOTSTRAP_GUI:-}" ]; }`; it and each
of its call sites are gates). A value mixing a key with other names (a path, a mount point) is not the key.
A line that names two or more variants as words (`for v in lite desktop`, `options: [lite, desktop, both]`) is a
variant list, so a gate too (per-variant file names count: `loraham-lhpc-lite.img.xz`; a directory or a suffix,
`logs-desktop/`, `x.desktop`, does not).
A gate line compares a key: shell `$K` as a test operand (`=`, `==`, `!=`, `-eq` ...), `[ -n/-z "$K" ]`,
`case "$K"`; in Python and workflow files also a bare `K ==`, `!=`, `in`, `if K`, `and/or/not K`.
Keys match whole words in any case (`VARIANT`, the slim list's and Python's `variant`).

tests/data/variant-gates.txt holds the reviewed census (`file|line text`). A new, changed or removed gate turns
this red until the list follows, after a review of the branch each image takes there and the check that holds it.
--print writes the generated census as `file:line|line text` (for the review of a changed gate; the list drops `:line`).
EXIT: 0 = the tree matches the list, 1 = it does not.
"""
from __future__ import annotations

import pathlib
import re
import sys
from collections import Counter

ROOT = pathlib.Path(__file__).resolve().parents[1]
SCAN = ("builder", "overlay", ".github/workflows")
LIST = ROOT / "tests" / "data" / "variant-gates.txt"
ASSIGN = re.compile(r"^\s*(?:local\s+|export\s+|readonly\s+)?([A-Za-z_]\w*)\s*=\s*(.+)$")
FUNC = re.compile(r"^\s*([A-Za-z_]\w*)\s*\(\)\s*\{(.*)\}\s*$")
ARM_SETS = re.compile(r"^\s*[\w|-]+\)\s+((?:[A-Z_][A-Z0-9_]*=\S+\s+)+);;")
OP = r"(?:==?|!=|-eq|-ne|-gt|-ge|-lt|-le)"


def variant_envs() -> dict:
    """{variant name: its env's {key: value}} for config/<variant>.env (the env files that set VARIANT=)."""
    out = {}
    for env in sorted((ROOT / "config").glob("*.env")):
        kv = dict(ln.split("=", 1) for ln in env.read_text().splitlines() if re.match(r"^[A-Z_][A-Z0-9_]*=", ln))
        if "VARIANT" in kv:
            out[kv["VARIANT"]] = kv
    return out


def keys() -> set:
    out = {k for kv in variant_envs().values() for k in kv}
    for path in files():
        for ln in path.read_text(errors="replace").splitlines():
            m = ARM_SETS.match(ln)
            if m:
                out.update(a.split("=", 1)[0] for a in m.group(1).split())
    return out


def files() -> list:
    out = []
    for top in SCAN:
        for p in sorted((ROOT / top).rglob("*")):
            if p.is_file() and b"\0" not in p.read_bytes()[:4096]:
                out.append(p)
    return out


def word(names) -> str:
    return r"(?:" + "|".join(sorted(map(re.escape, names))) + r")"


def code_lines(path: pathlib.Path) -> list:
    return [(n, ln) for n, ln in enumerate(path.read_text(errors="replace").splitlines(), 1)
            if ln.strip() and not ln.lstrip().startswith("#")]


def gate_re(names: set, bare: bool) -> re.Pattern:
    k = word(names)
    ref = r"\$\{?" + k + r"\b(?:[:#%^,][^}]*)?\}?\"?"
    forms = [ref + r"\s+" + OP + r"\s",                 # [ "$K" = x ]
             r"\s" + OP + r"\s+\"?" + ref,              # [ x = "$K" ]
             r"(?:\[\[?|\btest)\s+!?\s*-[nz]\s+\"?" + ref,  # [ -z "$K" ]
             r"\bcase\s+\"?" + ref]                     # case "$K" in
    if bare:  # Python and workflow expressions name keys without a `$`
        forms += [r"\b" + k + r"\b\s*(?:==|!=|\bin\b|\bnot\s+in\b)",   # K == "x"
                  r"(?:==|!=)\s*\b" + k + r"\b",                          # "x" == K
                  r"\b(?:if|elif|and|or|not)\s+" + k + r"\b"]             # if K: / if not K:
    return re.compile("|".join(forms), re.I)


def is_alias(rhs: str, names: set, bare: bool) -> bool:
    key = re.compile(r"^" + word(names) + r"$", re.I)
    if gate_re(names, bare).search(rhs):
        return True
    if bare:
        exprs = re.findall(r"\$\{\{(.*?)\}\}", rhs)
        env = re.search(r"environ(?:\.get\(|\[)\s*[\"']([A-Za-z_]\w*)[\"']", rhs)
        return (bool(env) and bool(key.match(env.group(1)))) or (
            bool(exprs) and all(any(key.match(w) for w in re.findall(r"\w+", e)) for e in exprs))
    refs = [r for r in re.findall(r"\$\{?([A-Za-z_]\w*)", rhs)]
    return bool(refs) and all(key.match(r) for r in refs)


def gates(path: pathlib.Path, base: set, enum: re.Pattern) -> list:
    lines = code_lines(path)
    bare = path.suffix in (".py", ".yml", ".yaml")
    names, funcs = set(base), set()
    for _ in range(2):  # an alias of an alias (VARIANT -> variant -> desktop) needs a second pass
        for _, ln in lines:
            f = FUNC.match(ln)
            if f:
                if gate_re(names, bare).search(f.group(2)):
                    funcs.add(f.group(1))
                continue
            for seg in ([ln] if path.suffix == ".py" else ln.split(";")):
                a = ASSIGN.match(seg)
                if a and not a.group(2).startswith("=") and is_alias(a.group(2), names, bare):
                    names.add(a.group(1))
    gate = gate_re(names, bare)
    call = re.compile(r"\b" + word(funcs) + r"\b") if funcs else None
    rel = path.relative_to(ROOT).as_posix()
    out = []
    for n, ln in lines:
        if gate.search(ln) or (call and call.search(ln)) or len(set(enum.findall(ln))) >= 2:
            out.append((f"{rel}|{ln.strip()}", f"{rel}:{n}"))
    return out


def census() -> list:
    base = keys()
    enum = re.compile(r"(?<![\w./])" + word(variant_envs()) + r"(?![\w/-])")
    return sorted(g for p in files() for g in gates(p, base, enum))  # (file|text, file:line); equal lines = two gates


def main() -> int:
    found = census()
    if sys.argv[1:] == ["--print"]:
        by_place = sorted(found, key=lambda g: (g[1].rsplit(":", 1)[0], int(g[1].rsplit(":", 1)[1])))
        print("\n".join(f"{at}|{text.split('|', 1)[1]}" for text, at in by_place))
        return 0
    tree = [text for text, _ in found]
    print("== config-key gates (generated census) = the reviewed list (tests/data/variant-gates.txt) ==")
    listed = sorted(ln for ln in LIST.read_text().splitlines() if ln and not ln.startswith("#"))
    if tree == listed:
        print(f"  ok: {len(tree)} gates, each reviewed")
        return 0
    print("  FAIL: the tree's gates differ from the reviewed list (< tree only, > list only):")
    for g in sorted((Counter(tree) - Counter(listed)).elements()):
        print(f"    < {g}")
    for g in sorted((Counter(listed) - Counter(tree)).elements()):
        print(f"    > {g}")
    return 1


if __name__ == "__main__":
    sys.exit(main())
