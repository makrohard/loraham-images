#!/usr/bin/env python3
"""Release image file names — the one place that spells them: lhpc-<IMAGE_NAME>-<version>.img.xz

IMAGE_NAME is a key of each config/<variant>.env. <version> is the controller version the image carries (N.N.N):
by the repo's rule an image tag and the controller in it have the same version, so it is the tag minus `v`.
The `.sha256` sidecar is the image name plus `.sha256`; the release's component report is components-<IMAGE_NAME>.txt.

    image_names.py <variant> <version>      -> prints the file name, or exits non-zero
    image_names.py --components <variant>   -> prints the component report's name, or exits non-zero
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


def stem_of(variant: str) -> str:
    stem = stems().get(variant)
    if not stem:
        raise ValueError(f"variant {variant!r} has no IMAGE_NAME in config/")
    return stem


def components_name(variant: str) -> str:
    return f"components-{stem_of(variant)}.txt"


def file_name(variant: str, version: str) -> str:
    stem = stem_of(variant)
    if not re.fullmatch(VERSION, version):
        raise ValueError(f"version {version!r} is not N.N.N")
    return f"lhpc-{stem}-{version}.img.xz"


def pi_pair(version: str) -> list:
    """The Pi pair's image names for a version: what every complete release carries (pc-headless may be absent)."""
    return [file_name(variant, version) for variant in ("lite", "desktop")]


def pi_reports() -> tuple:
    """The Pi pair's component report names."""
    return tuple(components_name(variant) for variant in ("lite", "desktop"))


def variant_of(name: str):
    """The variant an image file name belongs to, or None if it is not one of ours."""
    for variant, stem in stems().items():
        if stem and re.fullmatch(rf"lhpc-{re.escape(stem)}-{VERSION}\.img\.xz", name):
            return variant
    return None


if __name__ == "__main__":
    if len(sys.argv) != 3:
        sys.exit("usage: image_names.py <variant> <version> | --components <variant>")
    try:
        print(components_name(sys.argv[2]) if sys.argv[1] == "--components" else file_name(sys.argv[1], sys.argv[2]))
    except ValueError as e:
        sys.exit(f"image_names.py: {e}")
