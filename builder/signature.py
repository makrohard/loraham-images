#!/usr/bin/env python3
"""Deterministic change-signature for the release/refresh publisher — FAIL-CLOSED.

Signs over what determines image CONTENT provenance — per variant: the base image sha256, the
resolved loraham-pi-control commit, the installed-package-manifest sha256 (catches Debian/RPi
package updates), and the component-report sha256 (catches binary-channel/composition changes) —
NOT the image file hash (images are provenance-reproducible, not byte-reproducible). The monthly
refresh builds unconditionally and publishes a new dated release only when this signature changes.

For every image present in <dir> (*.img.xz, named by builder/image_names.py, any variant) the matching
provenance-<variant>.json must exist, parse, and carry all required fields — otherwise this EXITS NON-ZERO
(never prints an empty/partial signature that could mask a real change or ship an image without evidence).
An image whose name is not one of ours (an old or foreign name) is an error too, never skipped.
The signed parts are keyed by the variant, not the file name.

Usage: signature.py <dir>   -> prints a short hex signature, or exits non-zero with a reason.
"""
import glob
import hashlib
import json
import os
import sys

from image_names import variant_of

d = sys.argv[1] if len(sys.argv) > 1 else "."
REQUIRED = ("base_sha256", "lhpc_commit", "package_manifest_sha256",
            "component_report_sha256", "image_build_commit")
parts = []
# Every image in the release, whatever its variant (lite, desktop, pc-headless, ...).
images = sorted(os.path.basename(i) for i in glob.glob(os.path.join(glob.escape(d), "*.img.xz")))
for image in images:
    name = variant_of(image)
    if name is None:
        sys.exit(f"FATAL: {image} is not a release image name (builder/image_names.py)")
    p = os.path.join(d, f"provenance-{name}.json")
    if not os.path.exists(p):
        sys.exit(f"FATAL: {name} image present but provenance-{name}.json is missing")
    try:
        j = json.load(open(p))
    except Exception as e:
        sys.exit(f"FATAL: provenance-{name}.json is invalid JSON: {e}")
    missing = [f for f in REQUIRED if not j.get(f)]
    if missing:
        sys.exit(f"FATAL: provenance-{name}.json missing required field(s): {', '.join(missing)}")
    parts.append(
        f"{name}:base={j['base_sha256']}:lhpc={j['lhpc_commit']}"
        f":pkgs={j['package_manifest_sha256']}:comp={j['component_report_sha256']}"
        f":build={j['image_build_commit']}"
    )
if not parts:
    sys.exit("FATAL: no image + provenance pair found to sign")
sig = ";".join(sorted(parts))
print(hashlib.sha256(sig.encode()).hexdigest()[:16])
