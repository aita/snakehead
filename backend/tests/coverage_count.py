# SPDX-License-Identifier: MIT
"""How many functions of a folder of images `snkpy.front` translates, without the natives' signatures and with them;
and for what the others are refused. Nothing is run.

    python tests/coverage_count.py FOLDER [--most N]
"""

from __future__ import annotations

import argparse
import sys
from collections import Counter
from concurrent.futures import ProcessPoolExecutor
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent))

from py_runtime import load_image
from snkbe.table import Table, core_table
from snkpy.kinds import Kinds
from snkpy.front import Front, Refused
from snkpy.ops import extend
from vm_opcodes import NAMES

Key = tuple[str, tuple[int, ...]]
tables: list[Table] = []


def why(e: Refused) -> str:
    words = str(e).split()
    return " ".join(words[:-1] + [NAMES[int(words[-1].strip("()"))]]) if words[-1].strip("()").isdigit() else str(e)


def tries(path: Path) -> dict[Key, tuple[str, str]] | None:
    """Of each function why it is refused, without and with signatures; "": it is not."""
    if not tables:
        tables.append(core_table())
        extend(tables[0])
    try:
        image = load_image(path.read_bytes())
    except (ValueError, IndexError, UnicodeDecodeError):
        return None
    signed = image.signatures
    out: dict[Key, tuple[str, str]] = {}
    for f in image.functions.values():
        said: list[str] = []
        for natives in [{}, signed]:
            image.signatures = natives
            try:
                Front(Kinds(image, tables[0]), f, False, -1).translate()
                said.append("")
            except Refused as e:
                said.append(why(e))
            except Exception as e:
                said.append(f"FAULT {type(e).__name__}: {e} at {e.__traceback__.tb_next.tb_next.tb_lineno if e.__traceback__ and e.__traceback__.tb_next and e.__traceback__.tb_next.tb_next else 0}")
        out[(f.name, tuple(f.code))] = (said[0], said[1])
    return out


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("folder", type=Path)
    ap.add_argument("--most", type=int, default=0)
    opts = ap.parse_args()
    seen: dict[int, tuple[str, str]] = {}
    with ProcessPoolExecutor(4) as pool:
        for found in pool.map(tries, sorted(opts.folder.glob("*.shbc")), chunksize=4):
            for key, said in (found or {}).items():
                seen.setdefault(hash(key), said)
    n = len(seen)
    for i, label in enumerate(["without signatures", "with them"]):
        good = sum(not s[i] for s in seen.values())
        print(f"{label:20} {good} of {n} functions, {100 * good / n:.0f}%")
    for reason, k in Counter(s[1] for s in seen.values() if s[1]).most_common(opts.most):
        print(f"{k:7} {reason}")


if __name__ == "__main__":
    main()
