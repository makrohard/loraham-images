#!/usr/bin/env python3
"""Tests for builder/image_names.py — the release image file names, written out as users see them."""
from __future__ import annotations

import pathlib
import subprocess
import sys
import tempfile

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
if fails:
    sys.exit(1)
print("  image-names: all cases pass")
