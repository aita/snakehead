# SPDX-License-Identifier: MIT
"""== and a dict key of a union of many dataclasses that hold it: the checker looks at each class
once, not on every way through them."""
from dataclasses import dataclass


@dataclass(frozen=True)
class N0:
    left: "Node | None"
    right: "Node | None"


@dataclass(frozen=True)
class N1:
    left: "Node | None"
    right: "Node | None"


@dataclass(frozen=True)
class N2:
    left: "Node | None"
    right: "Node | None"


@dataclass(frozen=True)
class N3:
    left: "Node | None"
    right: "Node | None"


@dataclass(frozen=True)
class N4:
    left: "Node | None"
    right: "Node | None"


@dataclass(frozen=True)
class N5:
    left: "Node | None"
    right: "Node | None"


@dataclass(frozen=True)
class N6:
    left: "Node | None"
    right: "Node | None"


@dataclass(frozen=True)
class N7:
    left: "Node | None"
    right: "Node | None"


@dataclass(frozen=True)
class N8:
    left: "Node | None"
    right: "Node | None"


@dataclass(frozen=True)
class N9:
    left: "Node | None"
    right: "Node | None"


@dataclass(frozen=True)
class N10:
    left: "Node | None"
    right: "Node | None"


@dataclass(frozen=True)
class N11:
    left: "Node | None"
    right: "Node | None"


@dataclass(frozen=True)
class N12:
    left: "Node | None"
    right: "Node | None"


@dataclass(frozen=True)
class N13:
    left: "Node | None"
    right: "Node | None"


@dataclass(frozen=True)
class N14:
    left: "Node | None"
    right: "Node | None"


@dataclass(frozen=True)
class N15:
    left: "Node | None"
    right: "Node | None"


@dataclass(frozen=True)
class N16:
    left: "Node | None"
    right: "Node | None"


@dataclass(frozen=True)
class N17:
    left: "Node | None"
    right: "Node | None"


@dataclass(frozen=True)
class N18:
    left: "Node | None"
    right: "Node | None"


@dataclass(frozen=True)
class N19:
    left: "Node | None"
    right: "Node | None"


Node = N0 | N1 | N2 | N3 | N4 | N5 | N6 | N7 | N8 | N9 | N10 | N11 | N12 | N13 | N14 | N15 | N16 | N17 | N18 | N19


def same(a: Node, b: Node) -> bool:
    return a == b


def main() -> None:
    a: Node = N3(N7(None, None), None)
    names: dict[Node, str] = {a: "a", N19(a, a): "b"}
    print(same(a, N3(N7(None, None), None)), same(a, N3(N8(None, None), None)), names[N19(a, a)], a in names)


if __name__ == "__main__":
    main()
