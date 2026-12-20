#!/usr/bin/env python3
"""Tests for builder/prune-releases.py — what may be deleted, and what may never be.

The cases that matter are the ones a naive "keep the newest three tags" would get wrong: a
hand-made release older than the kept window, a draft that is somebody's retry in progress, and
a marked release that is missing a variant. Run offline against fixtures.
"""
from __future__ import annotations

import importlib.util
import pathlib
import sys

_builder = pathlib.Path(__file__).resolve().parents[1] / "builder"
sys.path.insert(0, str(_builder))   # prune-releases.py imports builder/image_names.py
_spec = importlib.util.spec_from_file_location("prune_releases", _builder / "prune-releases.py")
prune = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(prune)


def full(tag):
    return sorted(prune.required(tag, prune.COMPONENT_REPORTS[0]))


def rel(tag, *, bot=True, draft=False, assets=None):
    names = list(assets if assets is not None else full(tag))
    if bot:
        names.append("AUTO-RELEASE")
    return {"tagName": tag, "isDraft": draft, "assets": [{"name": n} for n in names]}


def check(name, got, want):
    if got != want:
        print(f"  FAIL {name}: got {got!r}, want {want!r}")
        sys.exit(1)
    print(f"  ok: {name}")


# FOUR complete releases in the current line, plus a draft, the line's .0 and an older
# release. Keeping three must delete exactly one — the oldest patch — and nothing else.
FIXTURE = [
    rel("v0.3.1"), rel("v0.3.2"), rel("v0.3.3"), rel("v0.3.4"),
    rel("v0.3.5", draft=True),
    rel("v0.2.9", bot=False), rel("v0.3.0", bot=False),
]

check("four marked + draft + two hand-made, keep 3 -> the oldest marked goes",
      prune.to_delete(FIXTURE, 3), ["v0.3.1"])

check("the .0 and an older line are never deleted, however few are kept",
      [t for t in prune.to_delete(FIXTURE, 1) if t in ("v0.2.9", "v0.3.0")], [])

# Authorship does not decide this. The maintainer's rule is about a release's POSITION in the
# series: a hand-made patch inside the range goes like any other, and the exemptions that remain
# are the ones with their own reason — the .0, older lines, drafts, incomplete releases.
HAND_MADE_IN_LINE = [
    rel("v0.3.0", bot=False),
    rel("v0.3.1", bot=False), rel("v0.3.2", bot=False), rel("v0.3.3", bot=False),
    rel("v0.3.4"), rel("v0.3.5"), rel("v0.3.6"),
]
check("a hand-made patch inside the range is deleted like any other",
      prune.to_delete(HAND_MADE_IN_LINE, 3), ["v0.3.1", "v0.3.2", "v0.3.3"])
check("a hand-made patch counts toward the retained three",
      prune.to_delete(HAND_MADE_IN_LINE, 6), [])


# --- deletion stops at the minor ----------------------------------------------------------
# The rule is "keep the newest three patches of the current line, and never touch the .0 that
# opens it or anything below". A plain "newest three overall" gets every case below wrong.

# A new minor has opened. Everything in the OLD line is now below the boundary, so no number of
# newer releases may reach it — even though only one patch exists above the .0.
NEXT_MINOR = [
    rel("v0.3.1"), rel("v0.3.2"), rel("v0.3.3"), rel("v0.3.4"),
    rel("v0.4.0", bot=False), rel("v0.4.1"),
]
check("a new minor puts the whole previous line out of reach",
      prune.to_delete(NEXT_MINOR, 3), [])
check("even keeping only one, nothing below the current .0 is touched",
      prune.to_delete(NEXT_MINOR, 1), [])

# Within the current line, the newest three patches stay and the rest go — the .0 never counts
# toward the three and is never a candidate.
DEEP_LINE = [
    rel("v0.4.0", bot=False),
    rel("v0.4.1"), rel("v0.4.2"), rel("v0.4.3"), rel("v0.4.4"), rel("v0.4.5"),
]
check("in one line, keep the newest three patches and delete the rest",
      prune.to_delete(DEEP_LINE, 3), ["v0.4.1", "v0.4.2"])
check("the .0 is not one of the three and is never deleted",
      [t for t in prune.to_delete(DEEP_LINE, 1) if t == "v0.4.0"], [])

# A bot-cut .0 would still be the boundary, not a candidate: what protects it is its position,
# not who made it.
check("a .0 is protected even when the bot cut it",
      prune.to_delete([rel("v0.5.0"), rel("v0.5.1"), rel("v0.5.2"),
                       rel("v0.5.3"), rel("v0.5.4")], 2), ["v0.5.1", "v0.5.2"])

# A draft of the next minor must not move the boundary and start protecting the current line.
check("an unpublished draft does not open a new line",
      prune.to_delete(DEEP_LINE + [rel("v0.5.0", draft=True)], 3), ["v0.4.1", "v0.4.2"])

check("keep 1 keeps only the newest marked release",
      prune.to_delete(FIXTURE, 1), ["v0.3.1", "v0.3.2", "v0.3.3"])

check("a draft is never deleted — it is a retry in progress",
      "v0.3.5" in prune.to_delete(FIXTURE, 1), False)

check("an incomplete marked release (Desktop missing) is not prunable",
      prune.to_delete([rel("v0.1.1", assets=["lhpc-pi-headless-0.1.1.img.xz", "SHA256SUMS"]),
                       rel("v0.1.2"), rel("v0.1.3"), rel("v0.1.4")], 3), [])

# An incomplete release must also not COUNT toward the retained three: it is what a retry looks
# for, and counting it would push a good release out of the window.
_no_provenance = [a for a in full("v0.2.1") if a != "provenance-desktop.json"]
check("an incomplete release neither counts nor is deleted",
      prune.to_delete([rel("v0.2.1", assets=_no_provenance), rel("v0.2.2"), rel("v0.2.3"),
                       rel("v0.2.4")], 3), [])

# The image file names carry the release's version (builder/image_names.py), written out here.
EVIDENCE = ["provenance-lite.json", "provenance-desktop.json", "packages-lite.txt", "packages-desktop.txt",
            "SHA256SUMS", "signature.txt"]
REPORTS = ["components-pi-headless.txt", "components-pi-desktop.txt"]


def asset_set(*images, reports=REPORTS):
    return list(images) + [i + ".sha256" for i in images] + EVIDENCE + list(reports)


NEW_0152 = asset_set("lhpc-pi-headless-0.15.2.img.xz", "lhpc-pi-desktop-0.15.2.img.xz")
check("a release with the versioned image names is complete",
      prune.prunable_releases([rel("v0.15.2", assets=NEW_0152)]), [((0, 15, 2), "v0.15.2")])
check("the same release with the old unversioned names is not",
      prune.prunable_releases([rel("v0.15.2", assets=asset_set(
          "loraham-lhpc-lite.img.xz", "loraham-lhpc-desktop.img.xz"))]), [])
check("a release of another version is complete with its own names",
      prune.prunable_releases([rel("v0.15.3", assets=asset_set(
          "lhpc-pi-headless-0.15.3.img.xz", "lhpc-pi-desktop-0.15.3.img.xz"))]), [((0, 15, 3), "v0.15.3")])
check("images named for another version do not complete it",
      prune.prunable_releases([rel("v0.15.2", assets=asset_set(
          "lhpc-pi-headless-0.15.1.img.xz", "lhpc-pi-desktop-0.15.1.img.xz"))]), [])
# Releases up to v0.16.14 keep the component reports' old names; a release made now has the new ones.
IMAGES_01614 = ("lhpc-pi-headless-0.16.14.img.xz", "lhpc-pi-desktop-0.16.14.img.xz")
for case, reports, complete in (
        ("old component report names", ["components-lite.txt", "components-desktop.txt"], True),
        ("one old and one new component report name", ["components-lite.txt", "components-pi-desktop.txt"], False),
        ("only one component report", ["components-pi-headless.txt"], False)):
    check(f"a release with {case} is {'complete' if complete else 'not complete'}",
          prune.prunable_releases([rel("v0.16.14", assets=asset_set(*IMAGES_01614, reports=reports))]),
          [((0, 16, 14), "v0.16.14")] if complete else [])
check("the completeness contract is the publisher's own asset set",
      sorted(prune.required("v0.15.2", prune.COMPONENT_REPORTS[0])) == sorted(NEW_0152), True)

check("nothing to do when there are no more than `keep` marked releases",
      prune.to_delete([rel("v0.1.1"), rel("v0.1.2")], 3), [])

check("a non-version tag is ignored entirely",
      prune.to_delete([rel("img-2026.09.01-0400", assets=full("v0.1.2")), rel("v0.1.1"), rel("v0.1.2"),
                       rel("v0.1.3"), rel("v0.1.4")], 3), ["v0.1.1"])

try:
    prune.to_delete(FIXTURE, 0)
except ValueError:
    print("  ok: keep=0 is refused")
else:
    print("  FAIL: keep=0 was accepted")
    sys.exit(1)

# The step that RUNS this script must not be gated on the tag being an automated one. It was,
# and retention therefore ran once in thirteen releases while every hand-made patch accumulated.
_wf = (pathlib.Path(__file__).resolve().parents[1]
       / ".github" / "workflows" / "build-images.yml").read_text()
_step = _wf[_wf.index("Prune superseded"):]
_step = _step[:_step.index("prune-releases.py")]
check("the prune step is not gated on the tag being marked",
      "marked" in _step and "if:" in _step, False)

print("  prune-releases: all cases pass")
