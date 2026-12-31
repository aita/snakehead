# SPDX-License-Identifier: MIT
"""The register VM's build options and their profiles (docs/build.md, "The register VM's
options"; docs/design/microcontroller.md, section 6), shared by runtime/vm/build.py (shvm on
this machine) and runtime/mcu/build.py (a board's firmware).

    --profile desktop | mcu | mcu-fast   the options' defaults
    --image ram | flash                  the image copied into RAM when it is loaded, or used in place
    --quicken on | off                   DYN instructions rewritten in place (needs --image ram)
    --caches on | off                    the per-instruction caches by name (256 entries each)
    --hot-sram on | off                  the dispatch loop and its helpers in SRAM (a board's
                                         .time_critical sections; nothing on a desktop)
    --dispatch goto | switch             computed goto (GCC's and Clang's) or a switch
    --narrow-lists on | off              lists of the fixed-width types at their width (list[u8] a
                                         byte an element), or as lists of ints and floats (less
                                         code: the list operations' narrow instances)

An option given overrides its profile's value.
"""
from __future__ import annotations

import argparse
import sys

# the standard modules over C libraries (docs/design/native-libs.md), and what links the system's
NATIVE = {"zlib": ["-lz"], "sqlite3": ["-lsqlite3"], "hashlib": [], "bz2": ["-lbz2"], "lzma": ["-llzma"], "zstd": ["-lzstd"],
          "socket": ["-lws2_32", "-liphlpapi"] if sys.platform == "win32" else [], "ssl": ["-lssl", "-lcrypto"]}
# ... and those whose library's sources are in runtime/native/DIRECTORY
KEPT = {"hashlib": "hacl"}

# shvm's collector where nobody names one (build.py --gc, `snakehead run --gc`, which reads this line): mini or incremental. (A board's
# profile has mini always)
DEFAULT_GC = "incremental"

PROFILES: dict[str, dict[str, str]] = {
    # a desktop: the image in RAM, quickened, with the caches
    "desktop": {"image": "ram", "quicken": "on", "caches": "on", "hot_sram": "off", "dispatch": "goto", "narrow_lists": "on"},
    # a microcontroller, RAM first: the image read in place from flash, no caches, the hot
    # paths in SRAM out of the XIP cache's way
    "mcu": {"image": "flash", "quicken": "off", "caches": "off", "hot_sram": "on", "dispatch": "goto", "narrow_lists": "on"},
    # a microcontroller, speed first: the image copied into RAM and quickened (its slots instead
    # of the caches' fixed tables)
    "mcu-fast": {"image": "ram", "quicken": "on", "caches": "off", "hot_sram": "on", "dispatch": "goto", "narrow_lists": "on"},
}

CHOICES = {"image": ("ram", "flash"), "quicken": ("on", "off"), "caches": ("on", "off"), "hot_sram": ("on", "off"),
           "dispatch": ("goto", "switch"), "narrow_lists": ("on", "off")}


def add_arguments(ap: argparse.ArgumentParser, default_profile: str) -> None:
    ap.add_argument("--profile", choices=sorted(PROFILES), default=default_profile,
                    help=f"the VM's options by profile (default {default_profile}): " + "; ".join(
                        f"{p}: " + ", ".join(f"{k.replace('_', '-')} {v}" for k, v in o.items()) for p, o in PROFILES.items()))
    for k, values in CHOICES.items():
        ap.add_argument("--" + k.replace("_", "-"), dest=k, choices=values, default=None,
                        help=f"overrides the profile's {k.replace('_', '-')}")


def options(a: argparse.Namespace) -> dict[str, str]:
    """The options in force: the profile's, with those given on the command line."""
    o = dict(PROFILES[a.profile])
    for k in CHOICES:
        v = getattr(a, k, None)
        if v is not None:
            o[k] = v
    if o["quicken"] == "on" and o["image"] != "ram":
        raise SystemExit("--quicken on rewrites instructions: it needs --image ram (instructions in flash cannot be written)")
    return o


def defines(o: dict[str, str], board: bool) -> list[str]:
    """The compiler's -D flags for options o; board: a microcontroller's build (--hot-sram)."""
    d = [f"-DSNAKEHEAD_VM_IMAGE_RAM={1 if o['image'] == 'ram' else 0}",
         f"-DSNAKEHEAD_VM_QUICKEN={1 if o['quicken'] == 'on' else 0}",
         f"-DSNAKEHEAD_VM_CACHES={1 if o['caches'] == 'on' else 0}",
         f"-DSNAKEHEAD_VM_NARROW_LISTS={1 if o['narrow_lists'] == 'on' else 0}"]
    if o["dispatch"] == "switch":
        d.append("-DSNAKEHEAD_VM_SWITCH")
    if board and o["hot_sram"] == "on":
        d.append("-DSNAKEHEAD_VM_HOT_SRAM=1")
    return d


def describe(o: dict[str, str]) -> str:
    return ", ".join(f"{k.replace('_', '-')} {v}" for k, v in o.items())


if __name__ == "__main__":
    # (a board's CMake build: the macros of a profile and options, one per line, without -D)
    import sys

    ap = argparse.ArgumentParser(description="prints the VM's macros for a board's build")
    add_arguments(ap, "mcu")
    for flag in defines(options(ap.parse_args()), board=True):
        print(flag[2:])
    sys.exit(0)
