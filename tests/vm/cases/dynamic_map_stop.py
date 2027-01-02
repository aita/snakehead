# SPDX-License-Identifier: MIT
# snakehead: mode=python
# A StopIteration that the function of a map() or a filter() raises ends the loop over it; its
# next() goes on with the next element (dynamic code's: f and p take and give Anys).
from typing import Any


def f(x: Any) -> Any:
    if x == 2:
        raise StopIteration
    return x


def p(x: Any) -> Any:
    if x == 2:
        raise StopIteration("p")
    return True


def main() -> None:
    xs = [0, 1, 2, 3]
    for how in range(9):
        try:
            if how == 0:
                for x in map(f, xs): print(x)
            elif how == 1: print(list(map(f, xs)))
            elif how == 2:
                for y in filter(p, xs): print(y)
            elif how == 3: print([a + 1 for a in map(f, xs)])
            elif how == 4:
                m = map(f, xs)
                print(next(m), next(m), next(m, -1), next(m, -2), next(m, -3))
            elif how == 5:
                for i, z in enumerate(map(f, xs)): print(i, z)
            elif how == 6:
                for u, w in zip(map(f, xs), xs): print(u, w)
            elif how == 7: print(sum(map(f, xs)))
            else: print(sorted(map(f, xs)), tuple(filter(p, xs)))
            print("after", how)
        except (StopIteration, RuntimeError) as e:
            print(how, type(e).__name__, e)


main()
