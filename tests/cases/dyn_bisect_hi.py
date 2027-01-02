# snakehead: mode=python
# hi=-1 is the whole list, as CPython's C bisect reads it (stdlib/_dyn_bisect.py); typed code has the
# same (stdlib/bisect.py, tests/cases/std_bisect.py).
import bisect


def main():
    xs = [1, 2, 2, 2, 3, 5, 8]
    print(bisect.bisect_left(xs, 2, 0, -1), bisect.bisect_right(xs, 2, 0, -1), bisect.bisect(xs, 9, hi=-1))
    print(bisect.bisect_left(xs, 2, 2, -2), bisect.bisect_right(xs, 2, 5, 2))
    bisect.insort_left(xs, 4, 0, -1)
    bisect.insort(xs, 0, hi=-1)
    print(xs)


main()
