"""The line a traceback names for an error in an element of a rewritten comprehension over several
lines (docs/design/hir-opt.md, fuse)."""

import traceback


def bad(x: int) -> int:
    if x > 1:
        raise ValueError("bad")
    return x


def one(k: int, xs: list[int]) -> None:
    if k == 0:
        print(sum([
            bad(x)
            for x in xs
        ]))
    elif k == 1:
        print(min([
            bad(x)
            for x in xs
        ]))
    elif k == 2:
        print(len([
            bad(x)
            for x in xs
        ]))
    elif k == 3:
        print(sum([
            0 +
            bad(x)
            for x in xs
        ], len(xs)))
    elif k == 4:
        print(sorted([
            bad(x)
            for x in xs
        ]))


for k in range(5):
    try:
        one(k, [1, 2])
    except Exception as e:
        print(k, traceback.extract_tb(e.__traceback__)[1].lineno)
