# SPDX-License-Identifier: MIT
"""Reflection's fields lists in the VM: reflect.fields() and dataclasses.fields() made many times (the
collector running among the records they make), Annotated extras as tags (a value struct's made
anew), metadata, and reflect.get() of a field reflection reads from step 2 on."""
from dataclasses import dataclass, field, fields
from typing import Annotated, Any

from snakehead import reflect


@dataclass(frozen=True)
class Range:
    lo: float
    hi: float


@dataclass
class Box:
    w: Annotated[float, Range(0.0, 9.0), "w", "width"] = 1.0
    tag: str = field(default="b", metadata={"k": 1, "f": 2.5, "s": "x", "n": None})
    n: int | None = None


class Plain:
    def __init__(self) -> None:
        self.a = 1


def main() -> None:
    total = 0.0
    names: list[str] = []
    for i in range(20000):
        b = Box(float(i % 7))
        for f in reflect.fields(b):
            r = reflect.tag(f, Range)
            if r is not None:
                total += r.hi + reflect.get(b, f.name, float)
            names = reflect.tags(f, str) if f.name == "w" else names
        for g in fields(Box):
            total += len(g.metadata)
    print(total, names)
    print(len(reflect.fields(Plain())))
    for g in fields(Box()):
        print(g.name, g.hash, sorted(g.metadata.keys()))
    try:
        print(reflect.get_optional(Box(), "n", int))
    except TypeError as e:
        print("TypeError", e)
    b = Box()
    b.n = 4
    print(reflect.get_optional(b, "tag", str))
    print([(f.name, f.kind.name, f.optional) for f in reflect.fields(Box)])


if __name__ == "__main__":
    main()
