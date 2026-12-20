#!/usr/bin/env python3
"""Tests for builder/image_names.py — the release image file names, written out as users see them."""
from __future__ import annotations

import json
import os
import pathlib
import subprocess
import sys
import tempfile

import yaml

ROOT = pathlib.Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "builder"))
import image_names

fails = 0


def check(name, got, want):
    global fails
    print(f"  {'ok' if got == want else 'FAIL'}: {name}" + ("" if got == want else f": got {got!r}, want {want!r}"))
    fails += got != want


def refused(variant, version):
    try:
        image_names.file_name(variant, version)
    except ValueError:
        return True
    return False


NAMES = {"lite": "lhpc-pi-headless-0.15.1.img.xz",
         "desktop": "lhpc-pi-desktop-0.15.1.img.xz",
         "pc-headless": "lhpc-pc-headless-0.15.1.img.xz"}
for variant, name in NAMES.items():
    check(f"{variant} is named {name}", image_names.file_name(variant, "0.15.1"), name)
    check(f"{name} maps back to {variant}", image_names.variant_of(name), variant)
for version in ("unknown", "v0.15.1", "", "0.15", "0.15.1-rc1"):
    check(f"version {version!r} is refused", refused("lite", version), True)
check("a variant without IMAGE_NAME is refused", refused("nosuch", "0.15.1"), True)
with tempfile.TemporaryDirectory() as tmp:
    (pathlib.Path(tmp) / "nokey.env").write_text("VARIANT=nokey\n")
    image_names.CONFIG, config = pathlib.Path(tmp), image_names.CONFIG
    try:
        check("a config with VARIANT but no IMAGE_NAME is refused", refused("nokey", "0.15.1"), True)
    finally:
        image_names.CONFIG = config
for name in ("loraham-lhpc-lite.img.xz", "lhpc-foo-0.15.1.img.xz", "lhpc-pi-headless-v0.15.1.img.xz",
             "lhpc-pi-headless-0.15.1.img.xz.sha256"):
    check(f"{name} is not one of ours", image_names.variant_of(name), None)
built = subprocess.run(["bash", str(ROOT / "builder" / "tag-matrix.sh"), "all", ""], check=True,
                       capture_output=True, text=True, cwd=ROOT).stdout
built = next(line for line in built.splitlines() if line.startswith("variants=")).split("=", 1)[1].split()
check("every variant the tag matrix builds has an image name",
      [v for v in built if not image_names.stems().get(v)], [])
cli = subprocess.run([sys.executable, str(ROOT / "builder" / "image_names.py"), "desktop", "0.15.1"],
                     capture_output=True, text=True, check=False)
check("the CLI prints the name", (cli.returncode, cli.stdout), (0, NAMES["desktop"] + "\n"))
cli = subprocess.run([sys.executable, str(ROOT / "builder" / "image_names.py"), "desktop", "unknown"],
                     capture_output=True, text=True, check=False)
check("the CLI fails on a bad version", (cli.returncode != 0, cli.stdout), (True, ""))

# Both publish jobs' own steps, run as the runner runs them, on stand-in build outputs and a gh that does nothing.
REPORTS = {"lite": "components-pi-headless.txt",
           "desktop": "components-pi-desktop.txt",
           "pc-headless": "components-pc-headless.txt"}
JOBS = yaml.safe_load((ROOT / ".github/workflows/build-images.yml").read_text())["jobs"]


def publish(job, variants, empty=None, missing=None):
    """(exit code, output, the component reports in rel/) of the job's step that fills rel/; `empty` and `missing` name
    the variant whose build left an empty component report, or none."""
    step = next(s["run"] for s in JOBS[job]["steps"] if "mkdir -p rel\n" in s.get("run", ""))
    with tempfile.TemporaryDirectory() as tmp:
        top = pathlib.Path(tmp)
        (top / "builder").symlink_to(ROOT / "builder")
        (top / "bin").mkdir()
        (top / "bin/gh").write_text("#!/bin/sh\n")
        (top / "bin/gh").chmod(0o755)
        for v in variants:
            image, logs = top / f"dl/image-{v}", top / f"dl/logs-{v}"
            image.mkdir(parents=True)
            logs.mkdir()
            (image / f"{v}.asset").write_text(NAMES[v] + "\n")
            for name in (NAMES[v], NAMES[v] + ".sha256"):
                (image / name).write_text("x")
            (logs / "lhpc-image.json").write_text(json.dumps(dict.fromkeys(
                ("base_sha256", "lhpc_commit", "package_manifest_sha256", "component_report_sha256",
                 "image_build_commit"), "x")))
            for name in ("lhpc-packages.log", "lhpc-versions.log", "lhpc-slim.log"):
                (logs / name).write_text(f"{name} of {v}")
        if empty:
            (top / f"dl/logs-{empty}/lhpc-versions.log").write_text("")
        if missing:
            (top / f"dl/logs-{missing}/lhpc-versions.log").unlink()
        run = subprocess.run(["bash", "-e", "-c", step], cwd=top, capture_output=True, text=True, check=False,
                             env={**os.environ, "PATH": f"{top}/bin:{os.environ['PATH']}", "TAG": "v0.15.1",
                                  "MARKED": "false", "EXPECTED_LHPC": "", "VARIANTS": " ".join(variants)})
        reports = {p.name: p.read_text() for p in (top / "rel").glob("components-*")}
        return run.returncode, run.stdout + run.stderr, reports


# A missing report: publish-tag ignores the failed copy and stops at its evidence check, publish-refresh at the copy.
for job, variants, stop in (
        ("publish-tag", ["lite", "desktop", "pc-headless"], "missing evidence: components-pi-desktop.txt"),
        ("publish-refresh", ["lite", "desktop"], "dl/logs-desktop/lhpc-versions.log")):
    code, _, reports = publish(job, variants)
    check(f"{job} gives each component report its image's name", (code, reports),
          (0, {REPORTS[v]: f"lhpc-versions.log of {v}" for v in variants}))
    code, out, _ = publish(job, variants, empty="desktop")
    check(f"{job} stops on an empty component report",
          (code, "missing evidence: components-pi-desktop.txt" in out), (1, True))
    code, out, _ = publish(job, variants, missing="desktop")
    check(f"{job} stops on a missing component report", (code, stop in out), (1, True))
if fails:
    sys.exit(1)
print("  image-names: all cases pass")
