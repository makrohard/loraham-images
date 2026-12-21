#!/usr/bin/env python3
"""Which components a variant may legitimately be missing.

The rule is LHPC's, not this repository's: `gui_unavailable_components()` names what cannot run
on this box. What differs by variant is what that ANSWER means. Lite has no toolkit, so the
answer is normal and those components may be absent. Desktop exists to provide the toolkit, so
the same answer is the defect — and applying Lite's allowance there would let a Desktop image
ship without the applications it is built for.
"""
from __future__ import annotations

import contextlib
import importlib.util
import io
import json
import os
import pathlib
import sys
import tempfile
import types
from unittest import mock

_spec = importlib.util.spec_from_file_location(
    "check_composition",
    pathlib.Path(__file__).resolve().parents[1] / "builder" / "check-composition.py")
cc = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(cc)


def check(name, got, want):
    if got != want:
        print(f"  FAIL {name}: got {got!r}, want {want!r}")
        sys.exit(1)
    print(f"  ok: {name}")


GUI = {"sideband", "loraham-voice"}

allow, broken = cc.omission_allowance("lite", GUI)
check("lite may omit every genuinely GUI-unavailable component", allow, GUI)
check("lite is not itself broken by that", broken, "")

allow, broken = cc.omission_allowance("desktop", GUI)
check("desktop may omit NOTHING", allow, set())
check("desktop naming GUI components is itself the defect", "toolkit is missing" in broken, True)
check("desktop names which ones", "sideband" in broken and "loraham-voice" in broken, True)

allow, broken = cc.omission_allowance("desktop", set())
check("a healthy desktop reports no defect", (allow, broken), (set(), ""))

allow, broken = cc.omission_allowance("lite", set())
check("a lite image with a full toolkit may still omit nothing", (allow, broken), (set(), ""))

# pc-headless has no GTK/X11 toolkit either: it takes Lite's allowance, never Desktop's "nothing may be absent".
allow, broken = cc.omission_allowance("pc-headless", GUI)
check("pc-headless may omit every genuinely GUI-unavailable component", allow, GUI)
check("pc-headless is not itself broken by that", broken, "")

# main(): the GUI-built check runs on desktop only. A fake LHPC (one stack, one GUI component whose source
# matches its pin) stands in for the installed one; only whether the GUI is built changes.
def run_main(variant, built):
    ns = types.SimpleNamespace
    comp = ns(id="voice-gtk", requires=[ns(gui=True)], source=ns(path="src/voice", pin_commit="a" * 40))
    stack = ns(id="voice", components=[comp])
    with tempfile.TemporaryDirectory() as tmp:
        class Svc:
            _paths = ns(resolve_source=lambda p: pathlib.Path(tmp))
            _system = None

            def config(self):
                return {}

            def stacks(self):
                return [stack]

            def binary_spec(self, sid):
                return None

            def gui_unavailable_components(self, st):
                return []

            def is_built(self, c):
                return built
        core = types.ModuleType("lhpc.core")
        core.binary_receipt = ns()
        core.source_registry = ns(verify_identity=lambda *a: ("rec", ""))
        fakes = {"lhpc": types.ModuleType("lhpc"), "lhpc.core": core, "lhpc.core.services": ns(ControllerService=Svc)}
        git = ns(run=lambda *a, **k: ns(stdout="a" * 40 + "\n"))                # git rev-parse HEAD: the pin
        # Every patch is undone when main() returns: the next case and anything after it see the real ones.
        with mock.patch.dict(sys.modules, fakes), mock.patch.dict(os.environ, {"VARIANT": variant}), \
                mock.patch.object(cc, "subprocess", git), mock.patch.object(cc, "REPORT", f"{tmp}/report.json"), \
                contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()):
            rc = cc.main()
        with open(f"{tmp}/report.json", encoding="utf-8") as fh:
            problems = json.load(fh)["problems"]
    return rc, [p for p in problems if "Desktop must build is not built" in p]


NOT_BUILT = ["voice/voice-gtk: a GUI component that Desktop must build is not built"]
check("desktop: a GUI component not built is a problem", run_main("desktop", False), (1, NOT_BUILT))
check("desktop: a built GUI component is none", run_main("desktop", True), (0, []))
check("lite: an unbuilt GUI component is no problem", run_main("lite", False), (0, []))
check("pc-headless: an unbuilt GUI component is no problem", run_main("pc-headless", False), (0, []))

print("  composition policy: all cases pass")
