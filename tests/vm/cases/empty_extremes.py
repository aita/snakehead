# min() and max() of an empty list: CPython's ValueError, whatever the elements' type and key=


def tried(which: int, xs: list[int], fs: list[float], ss: list[str], ts: list[tuple[int, str]]) -> str:
    try:
        if which == 0:
            return str(min(xs))
        if which == 1:
            return str(max(fs))
        if which == 2:
            return min(ss)
        if which == 3:
            return str(max(ts))
        if which == 4:
            return str(min(xs, key=lambda x: -x))
        return max(ss, key=lambda s: len(s))
    except ValueError as e:
        return str(e)


def main() -> None:
    xs, fs, ss, ts = [2, 1], [0.5], ["b", "ab"], [(1, "x"), (1, "y")]
    for which in range(6):
        print(tried(which, xs[2:], fs[1:], ss[2:], ts[2:]), "/", tried(which, xs, fs, ss, ts))


if __name__ == "__main__":
    main()
