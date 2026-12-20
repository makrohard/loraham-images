#!/usr/bin/env python3
"""Tests for assets/desktop/mdview: the rendered HTML goes into a private per-user folder (0700, files 0600),
never world-readable into the shared temp dir, no script of a document runs and no form of it is sent. Runs mdview's own render() with a stub markdown module."""
from __future__ import annotations

import os
import pathlib
import stat
import sys
import tempfile
import types

ROOT = pathlib.Path(__file__).resolve().parents[1]
SRC = (ROOT / "assets/desktop/mdview").read_text()
MAIN = "sys.exit(main())"
CSP = """<meta http-equiv="Content-Security-Policy" content="script-src 'none'; object-src 'none'; frame-src 'none'; form-action 'none'">"""
fails = 0


def check(name, got, want):
    global fails
    print(f"  {'ok' if got == want else 'FAIL'}: {name}" + ("" if got == want else f": got {got!r}, want {want!r}"))
    fails += got != want


def load(env):
    """mdview's code without its last line (no browser start), OUTDIR taken from env."""
    assert SRC.rstrip().endswith(MAIN), "mdview no longer ends with " + MAIN
    old = {k: os.environ.get(k) for k in env}
    os.environ.update({k: v for k, v in env.items() if v is not None})
    for k, v in env.items():
        if v is None:
            os.environ.pop(k, None)
    try:
        ns = {"__name__": "mdview"}
        exec(compile(SRC.rstrip()[: -len(MAIN)], "mdview", "exec"), ns)
        return ns
    finally:
        for k, v in old.items():
            if v is None:
                os.environ.pop(k, None)
            else:
                os.environ[k] = v


def mode(p):
    return oct(stat.S_IMODE(os.stat(p).st_mode)) if os.path.exists(p) else "missing"


sys.modules["markdown"] = types.SimpleNamespace(markdown=lambda text, extensions=(): text)
os.umask(0o022)
shared = tempfile.gettempdir()
names = set()   # the outputs' basenames: none may land in the shared temp dir
with tempfile.TemporaryDirectory() as tmp:
    docs = pathlib.Path(tmp, "docs")
    docs.mkdir()
    a, b = docs / "a.md", docs / "b.md"
    a.write_text('first page <a href="b.md">next</a>')
    b.write_text("second page")
    a.chmod(0o600)
    for case, env, want_dir in (
        ("XDG_RUNTIME_DIR set", {"XDG_RUNTIME_DIR": f"{tmp}/run", "HOME": f"{tmp}/home"}, f"{tmp}/run/mdview"),
        ("no XDG_RUNTIME_DIR", {"XDG_RUNTIME_DIR": None, "HOME": f"{tmp}/home"}, f"{tmp}/home/.cache/mdview"),
    ):
        os.makedirs(f"{tmp}/run", exist_ok=True)
        os.makedirs(f"{tmp}/home/.cache/mdview", mode=0o755, exist_ok=True)  # a folder left open: made private again
        ns = load(env)
        out = ns["render"](str(a))
        out_b = ns["outpath"](str(b))
        check(f"{case}: a.md output in the private folder", os.path.dirname(out), want_dir)
        check(f"{case}: b.md output in the private folder", os.path.dirname(out_b), want_dir)
        check(f"{case}: folder is 0700", mode(want_dir), "0o700")
        check(f"{case}: a.md output is 0600", mode(out), "0o600")
        check(f"{case}: b.md output is 0600", mode(out_b), "0o600")
        check(f"{case}: link points at the b.md output", f'href="file://{out_b}"' in pathlib.Path(out).read_text(), True)
        for page, text in ((out, "first page"), (out_b, "second page")):
            html = pathlib.Path(page).read_text()
            check(f"{case}: scripts and forms are forbidden before the {text}'s own text", html.count(CSP) == 1 and html.index(CSP) < html.index(text), True)
        names |= {os.path.basename(out), os.path.basename(out_b)}
check("no output of this run in the shared temp dir", sorted(n for n in names if os.path.exists(os.path.join(shared, n))), [])

print(f"mdview: {'FAIL ' + str(fails) if fails else 'all ok'}")
sys.exit(1 if fails else 0)
