# The line a traceback names for an error in a rewritten comprehension or chain of strs over several
# lines (compiler/ocaml/src/opt): the element's, the int's
import traceback


def bad(x: int) -> int:
    if x > 1:
        raise ValueError("bad")
    return x


def one(k: int, xs: list[int], big: int, s: str) -> None:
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
    elif k == 5:
        print(sum([
            bad(x) * 1.0
            for x in xs
        ], 0.0))
    elif k == 6:
        print("a" + s +
              str(big) +
              s)
    elif k == 7:
        print("a" + s +
              f"{s}" + str(
                  big) +
              str(bad(3)))


for k in range(8):
    try:
        one(k, [1, 2], 10**5000, "s")
    except Exception as e:
        print(k, traceback.extract_tb(e.__traceback__)[1].lineno)
