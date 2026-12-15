"""Item stores and augmented item assignments go through the containers' set() (elements are
values, SPEC.md 5.3 T7): read, combined and stored back as CPython's __getitem__ and __setitem__,
an element that changes in place (a list's += and *=, a set's |=) changed in place and seen by
its aliases, the errors CPython raises."""


def main() -> None:
    xs: list[int] = [1, 2, 3]
    xs[0] = 10
    xs[-1] += 5
    for i in range(len(xs)):
        xs[i] *= 2
    inner = [1, 2]
    ll: list[list[int]] = [inner, [3]]
    ll[0] += [9]
    ll[1] = [7, 8]
    ll[0] *= 2
    print(xs, ll, inner)
    fs: list[float] = [1.0, 2.0]
    fs[1] /= 4.0
    d: dict[str, int] = {"a": 1}
    d["a"] += 41
    d["b"] = 2
    runs: dict[str, list[int]] = {"r": inner}
    runs["r"] += [0]
    tags: dict[str, set[str]] = {"t": {"x"}}
    alias = tags["t"]
    tags["t"] |= {"y"}
    b = bytearray(b"abc")
    b[0] = 65
    b[1] += 1
    ss: list[str] = ["x"]
    ss[0] += "y"
    print(fs, d, inner, sorted(alias), b, ss)
    try:
        fs[0] /= 0.0
    except ZeroDivisionError as e:
        print("ZeroDivisionError", e)
    try:
        xs[5] = 1
    except IndexError as e:
        print("IndexError", e)
    try:
        xs[-9] += 1
    except IndexError as e:
        print("IndexError", e)
    try:
        d["zz"] += 1
    except KeyError as e:
        print("KeyError", e)
    try:
        b[2] += 300
    except ValueError as e:
        print("ValueError", e)
    print(xs, d, b)


if __name__ == "__main__":
    main()
