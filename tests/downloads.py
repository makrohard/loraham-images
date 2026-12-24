#!/usr/bin/env python3
"""A download that breaks off is tried again: the check that runs before a release is published, the reads of the
Raspberry Pi OS lists and of the binary index, the function provision.sh carries for itself, and no builder script or
workflow step that downloads without it. Offline."""
from __future__ import annotations

import importlib.util
import io
import pathlib
import re
import subprocess
import sys
import tempfile
import time
import urllib.error

import yaml

ROOT = pathlib.Path(__file__).resolve().parents[1]
WORKFLOW = (ROOT / ".github/workflows/build-images.yml").read_text()
checks: list[tuple[str, bool]] = []


def step(name: str) -> str:
    """The script of the workflow step whose name starts with `name`, as written."""
    return next(s["run"] for job in yaml.safe_load(WORKFLOW)["jobs"].values() for s in job["steps"]
                if s.get("name", "").startswith(name))


def run(work: pathlib.Path, script: str, tool: str, text: str) -> subprocess.CompletedProcess:
    """Run `script` in `work` with `text` as its command `tool` and a `sleep` that does not wait."""
    (work / "builder").symlink_to(ROOT / "builder")
    (work / "bin").mkdir()
    for name, body in ((tool, text), ("sleep", "")):
        (work / "bin" / name).write_text(f"#!/bin/sh\n{body}\n")
        (work / "bin" / name).chmod(0o755)
    # No stdin: with a socket there, bash takes itself for a remote login and reads ~/.bashrc, PATH included.
    return subprocess.run(["bash", "-e", "-c", script], cwd=work, stdin=subprocess.DEVNULL, capture_output=True,
                          text=True, timeout=30, env={"PATH": f"{work}/bin:/usr/bin:/bin", "TAG": "v1"})


def tries(work: pathlib.Path) -> int:
    log = work / "tries"
    return len(log.read_text().splitlines()) if log.exists() else 0


def verify_step(fails: int, damage: bool = False, second: str = "cp rel/* verify/") -> tuple[int, int, bool]:
    """The workflow's "Verify the uploaded assets" step as written, with a `gh` whose first `fails`
    downloads break off with a.img.xz in place, and whose next one runs `second`.
    Returns (exit status, downloads tried, published)."""
    with tempfile.TemporaryDirectory() as d:
        work = pathlib.Path(d)
        (work / "rel").mkdir()
        for asset in ("a.img.xz", "b.img.xz"):
            (work / "rel" / asset).write_text("image\n")
        r = run(work, step("Verify the uploaded assets"), "gh", f"""case "$2" in
  download) echo x >> tries
    if [ "$(wc -l < tries)" -le {fails} ]; then cp rel/a.img.xz verify/; exit 1; fi
    {second}; {"echo other > verify/a.img.xz" if damage else ""} ;;
  edit) touch published ;;
esac""")
        return r.returncode, tries(work), (work / "published").exists()


checks += [
    ("one broken-off download does not stop a release", verify_step(1) == (0, 2, True)),
    ("three do, and nothing is published", verify_step(3) == (1, 3, False)),
    ("an asset that differs is refused at once", verify_step(0, damage=True) == (1, 1, False)),
    ("a file of a broken-off try does not count for the next",
     verify_step(1, second="cp rel/b.img.xz verify/") == (1, 2, False)),
]


def pi_base(fails: int) -> tuple[int, str, int]:
    """resolve-base.sh as written, with a `curl` whose first `fails` tries break off after half an answer.
    Returns (exit status, output, tries)."""
    image = "2026-01-02-raspios-trixie-arm64-lite.img.xz"
    with tempfile.TemporaryDirectory() as d:
        work = pathlib.Path(d)
        r = run(work, "bash builder/resolve-base.sh raspios_lite_arm64", "curl", f"""echo x >> tries
for url in "$@"; do :; done
if [ "$(wc -l < tries)" -le {fails} ]; then echo raspios_lite_arm64-2025-01-01; exit 18; fi
case "$url" in
  *.sha256) echo {"a" * 64} x ;;
  */images/) echo raspios_lite_arm64-2026-01-02 ;;
  *) echo {image} ;;
esac""")
        return r.returncode, r.stdout, tries(work)


base = ("https://downloads.raspberrypi.com/raspios_lite_arm64/images/raspios_lite_arm64-2026-01-02/"
        f"2026-01-02-raspios-trixie-arm64-lite.img.xz {'a' * 64}\n")
checks += [
    ("half an answer is asked for again and not used", pi_base(1) == (0, base, 4)),
    ("three broken-off answers name no image", pi_base(3) == (1, "", 3)),
]


def provision_try3(fails: int) -> tuple[int, str, int]:
    """provision.sh's `try3` as written, around a `git` that fails `fails` times. Returns (exit status, output, tries)."""
    text = (ROOT / "builder/provision.sh").read_text()
    line = next((ln for ln in text.splitlines() if ln.startswith("try3()")), "")
    with tempfile.TemporaryDirectory() as d:
        work = pathlib.Path(d)
        r = run(work, f"{line}\ntry3 git clone x", "git",
                f'echo x >> tries; [ "$(wc -l < tries)" -gt {fails} ] && echo cloned')
        return r.returncode, r.stdout, tries(work)


checks += [
    ("the container's third try counts", provision_try3(2) == (0, "cloned\n", 3)),
    ("its third failure is a failure", provision_try3(3) == (1, "", 3)),
]

spec = importlib.util.spec_from_file_location("check_binary_index", ROOT / "builder/check-binary-index.py")
index = importlib.util.module_from_spec(spec)
spec.loader.exec_module(index)


def index_read(*answers) -> tuple[object, int]:
    """`_read` of a URL whose tries answer `answers` in turn: (text or the error's type, tries)."""
    seen = []

    def urlopen(url, timeout):
        seen.append(url)
        answer = answers[len(seen) - 1]
        if isinstance(answer, Exception):
            raise answer
        return io.BytesIO(answer)

    index.urllib.request.urlopen, real = urlopen, index.urllib.request.urlopen
    time.sleep, slept = (lambda s: None), time.sleep
    try:
        return index._read("https://example.invalid/x"), len(seen)
    except Exception as exc:
        return type(exc).__name__, len(seen)
    finally:
        index.urllib.request.urlopen, time.sleep = real, slept


down = urllib.error.URLError("connection reset")
gone = urllib.error.HTTPError("u", 404, "Not Found", None, None)
checks += [
    ("the index is read on a later try", index_read(down, down, b"text") == ("text", 3)),
    ("three failed tries are a failure", index_read(down, down, down) == ("URLError", 3)),
    ("a missing file is not asked for again", index_read(gone, b"text") == ("HTTPError", 1)),
]

DOWNLOAD = re.compile(r"\bgit\b[^|;&]*\b(clone|fetch|ls-remote)\b|\bcurl -|\bwget\b|\bgh release download\b")
# Not a download that decides a run: the image's own console, a comparison that falls back to "publish".
EXEMPT = re.compile(r"--max-time 5 |2>/dev/null \|\| true$")


def undeclared(text: str) -> list[str]:
    """The downloads in `text` that are neither tried again nor in a one-line function its callers try again."""
    def declared(ln: str) -> bool:
        name = re.match(r"\s*(\w+)\(\) \{", ln)
        if name:
            uses = re.findall(rf"(\bretry 3 )?\b{name[1]}\b(?!\(\))", re.sub(r"(?m)^\s*#.*", "", text))
            return bool(uses) and all(uses)
        return bool(re.search(r"(?<!-)\bretry 3 |\btry3 |--retry 3 .*--retry-all-errors", ln))

    return [ln.strip() for ln in text.splitlines() if not ln.lstrip().startswith("#") and DOWNLOAD.search(ln)
            and not declared(ln) and not EXEMPT.search(ln)]


sources = {p.name: p.read_text() for p in sorted((ROOT / "builder").rglob("*.sh"))} | {"build-images.yml": WORKFLOW}
found = {name: bad for name, text in sources.items() if (bad := undeclared(text))}
checks += [
    (f"no download without a retry {found or ''}", not found),
    ("the search finds one", undeclared("x\n  git clone a b\n# git clone c") == ["git clone a b"]),
    ("curl's own --retry alone does not count", undeclared("curl -f --retry 3 -o x y") != []),
    ("a function that downloads counts by its callers",
     [bool(undeclared("get() { curl -f x; }\n" + use)) for use in ("retry 3 get", "get", "retry 3 get\nget")]
     == [False, True, True]),
]

for name, ok in checks:
    print(f"  {'ok' if ok else 'FAIL'}: {name}")
print(f"  {len(checks)} checks")
sys.exit(0 if all(ok for _, ok in checks) else 1)
