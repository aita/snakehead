# SPDX-License-Identifier: MIT
"""d.get(k) and d.pop(k, None) of a dict whose values are a union, or may be None themselves."""


class P:
    def __init__(self, n: int) -> None:
        self.n = n


Value = int | str | P | list[int]


def show(v: Value | None) -> str:
    if v is None:
        return "None"
    if isinstance(v, P):
        return f"P{v.n}"
    if isinstance(v, str):
        return "str " + v
    if isinstance(v, list):
        return f"list {v}"
    return f"int {v}"


def main() -> None:
    d: dict[str, Value] = {"a": 1, "b": "x", "c": P(3), "d": [4]}
    print([show(d.get(k)) for k in ["a", "b", "c", "d", "e"]])
    print(show(d.get("a", None)), show(d.get("e", None)), show(d.get("e", "other")))
    v = d.get("a")
    if isinstance(v, int):
        print(v + 1)
    if (w := d.get("e")) is None:
        print("no e")
    print(show(w), type(d.get("b")).__name__)
    print(show(d.pop("b", None)), show(d.pop("b", None)), len(d))
    e: dict[int, int | None] = {1: 5, 2: None}
    print(e.get(1), e.get(2), e.get(3), e.get(1, 9), e.get(3, 9), e.pop(1, None), e.pop(1, None))
    f: dict[int, int | str | None] = {1: 5, 2: None, 3: "x"}
    print([f.get(k) for k in range(5)])
    g: dict[int, list[int] | None] = {1: [5], 2: None}
    print(g.get(1), g.get(2), g.get(3))
    h: dict[int, P | None] = {1: P(6), 2: None}
    p = h.get(1)
    print(p.n if p is not None else 0, h.get(2) is None, h.get(3) is None)


main()
