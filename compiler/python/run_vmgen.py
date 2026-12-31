# SPDX-License-Identifier: MIT
"""Runs the VM's generator (vm/vmgen.py) on programs' HIR as JSON (`snakehead emit hir`), for tests/selfhost_test.py.

    run_vmgen.py [--repeat N] LIST       LIST: lines of `HIR.json IMAGE`, the image's hex digits written
"""

from __future__ import annotations

import sys
from time import perf_counter

from base.hostio import read_text, write_text
from base.json_value import parse
from base.not_ported import NotPorted
from hir.hir_json import read_document
from vm.image import Unsupported
from vm.vmgen import compile_program


def main() -> None:
    # (the passes walk trees: as deep as the native stack holds)
    sys.setrecursionlimit(100_000)
    args = sys.argv[1:]
    repeat = 1
    if len(args) == 3 and args[0] == "--repeat":
        repeat = int(args[1])
        args = args[2:]
    if len(args) != 1:
        print("usage: run_vmgen.py [--repeat N] LIST")
        sys.exit(2)
    reading = 0.0
    running = 0.0
    images = 0
    size = 0
    for line in read_text(args[0]).splitlines():
        path, _, out = line.partition(" ")
        text = read_text(path)
        start = perf_counter()
        doc = read_document(parse(text))
        reading += perf_counter() - start
        try:
            best = 0.0
            image = bytearray()
            for i in range(repeat):
                start = perf_counter()
                image = compile_program(doc.program)
                took = perf_counter() - start
                best = took if i == 0 else min(best, took)
            running += best
            images += 1
            size += len(image)
            write_text(out, image.hex())
            print(f"image {path}")
        except NotPorted as e:
            print(f"not-ported {path} {e.what}")
        except Unsupported as e:
            print(f"unsupported {path} {e.text}")
    print(f"{images} images, {size} bytes; read {reading:.3f} s, generate {running:.3f} s")


if __name__ == "__main__":
    main()
