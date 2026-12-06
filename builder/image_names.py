#!/usr/bin/env python3
"""Release image file names — the one place that spells them: lhpc-<IMAGE_NAME>-<version>.img.xz

IMAGE_NAME is a key of each config/<variant>.env. <version> is the controller version the image carries (N.N.N):
by the repo's rule an image tag and the controller in it have the same version, so it is the tag minus `v`.
The `.sha256` sidecar is the image name plus `.sha256`.

    image_names.py <variant> <version>   -> prints the file name, or exits non-zero
"""
import re
import sys
from pathlib import Path

CONFIG = Path(__file__).resolve().parent.parent / "config"
VERSION = r"\d+\.\d+\.\d+"


def stems() -> dict:
    """{variant: IMAGE_NAME} for every config/<variant>.env that sets VARIANT= (KEY=VALUE lines, the last one wins,
    as builder/lib.sh load_env reads them)."""
    out = {}
    for path in sorted(CONFIG.glob("*.env")):
        kv = dict(re.findall(r"(?m)^([A-Z_][A-Z0-9_]*)=(.*?)\r?$", path.read_text()))
        if kv.get("VARIANT"):
            out[kv["VARIANT"]] = kv.get("IMAGE_NAME", "")
    return out


def file_name(variant: str, version: str) -> str:
    stem = stems().get(variant)
    if not stem:
        raise ValueError(f"variant {variant!r} has no IMAGE_NAME in config/")
    if not re.fullmatch(VERSION, version):
        raise ValueError(f"version {version!r} is not N.N.N")
    return f"lhpc-{stem}-{version}.img.xz"


def pi_pair(version: str) -> list:
    """The Pi pair's image names for a version: what every complete release carries (pc-headless may be absent)."""
    return [file_name(variant, version) for variant in ("lite", "desktop")]


def variant_of(name: str):
    """The variant an image file name belongs to, or None if it is not one of ours."""
    for variant, stem in stems().items():
        if stem and re.fullmatch(rf"lhpc-{re.escape(stem)}-{VERSION}\.img\.xz", name):
            return variant
    return None


if __name__ == "__main__":
    if len(sys.argv) != 3:
        sys.exit("usage: image_names.py <variant> <version>")
    try:
        print(file_name(sys.argv[1], sys.argv[2]))
    except ValueError as e:
        sys.exit(f"image_names.py: {e}")
