"""probe: what it rewrites, and each precondition that fails."""

from dataclasses import dataclass


@dataclass(frozen=True)
class Point:
    x: int


def dicts(d: dict[str, int], fs: dict[str, float], ps: dict[Point, int], w: str) -> None:
    d[w] = d.get(w, 0) + 1
    d[w] = 1 + d.get(w, 0)
    if w in d:
        d[w] += 1
    else:
        d[w] = 1
    if w not in d:
        d[w] = 1
    else:
        d[w] += 1
    fs[w] = fs.get(w, 0.0) + 1.0
    d[w] = d.get(w, 0) + int(w)
    ps[Point(1)] = ps.get(Point(1), 0) + 1
    p = Point(2)
    ps[p] = ps.get(p, 0) + 1
    d[w] = d.get(w + "s", 0) + 1
    if w in fs:
        fs[w] += 1.0
    else:
        fs[w] = 1.0


def main() -> None:
    d = {"1": 1}
    dicts(d, {"1": 0.5}, {Point(1): 1}, "1")
    print(d)


if __name__ == "__main__":
    main()
