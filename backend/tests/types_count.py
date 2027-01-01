# SPDX-License-Identifier: MIT
"""How much the bytecode says of its registers' types: mir.md's count (section 6), over the images of a folder.

For every reachable instruction that writes a register: is the type of what it writes known without a run?

    python tests/types_count.py FOLDER [--most N]     # N: the natives most often called without a signature
"""

from __future__ import annotations

import argparse
import sys
from collections import Counter
from concurrent.futures import ProcessPoolExecutor
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent))

from snkpy.flow import Flow, grade
from snkpy.image import read_image
from snkpy.natives import Signature, read_signatures
from snkpy.opcodes import CALLN
from vm_opcodes import NAMES

SIGNATURES = HERE.parent / "snkpy" / "natives.sig"


Key = tuple[str, tuple[int, ...]]


def count(path: Path) -> dict[Key, tuple[Counter[str], Counter[str]]] | None:
    """By function: the writes by grade, without signatures and with them; and what is not known then, by its source."""
    sigs = read_signatures(SIGNATURES.read_text())
    try:
        image = read_image(path.read_bytes())
    except (ValueError, IndexError, UnicodeDecodeError):
        return None
    out: dict[Key, tuple[Counter[str], Counter[str]]] = {}
    for f in image.functions.values():
        counts: Counter[str] = Counter()
        lacking: Counter[str] = Counter()
        out[(f.name, tuple(f.code))] = (counts, lacking)
        for label, natives in [("none", dict[str, Signature]()), ("signed", sigs)]:
            flow = Flow(image, f, natives)
            flow.run()
            for s in flow.before:
                flow.regs = dict(flow.before[s])
                for pc in flow.block(s):
                    writes = flow.result(pc)
                    flow.step(pc)
                    if not writes:
                        continue
                    g = grade(flow.regs[f.code[pc] >> 8 & 255])
                    counts[f"{label} {g}"] += 1
                    op = f.code[pc] & 255
                    if label == "signed" and g != "exact":
                        lacking[f"{g}: {image.natives[f.code[pc + 1]] if op == CALLN else NAMES[op]}"] += 1
    return out


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("folder", type=Path)
    ap.add_argument("--most", type=int, default=0)
    opts = ap.parse_args()
    paths = sorted(opts.folder.glob("*.shbc"))
    counts: Counter[str] = Counter()
    lacking: Counter[str] = Counter()
    seen: set[int] = set()  # (each function once, whatever images it is in)
    unread = 0
    with ProcessPoolExecutor(4) as pool:
        for found in pool.map(count, paths, chunksize=8):
            if found is None:
                unread += 1
                continue
            for key, (c, k) in found.items():
                if hash(key) not in seen:
                    seen.add(hash(key))
                    counts += c
                    lacking += k
    print(f"{len(paths) - unread} images of {len(paths)}, {len(seen)} functions")
    for label in ["none", "signed"]:
        n = sum(counts[f"{label} {g}"] for g in ["exact", "reference", "unknown"])
        parts = ", ".join(f"{g} {100 * counts[f'{label} {g}'] / n:.1f}%" for g in ["exact", "reference", "unknown"])
        print(f"{'with the signatures' if label == 'signed' else 'without signatures':20} {n} writes: {parts}")
    for name, k in lacking.most_common(opts.most):
        print(f"{k:7} {name}")


if __name__ == "__main__":
    main()
