# SPDX-License-Identifier: MIT
# A field of a union of many classes keeps what it refers to while much is made and dropped around it: a collector that moves what it
# keeps rewrites the field itself.
from __future__ import annotations

from dataclasses import dataclass


@dataclass
class Num:
    n: int


@dataclass
class Name:
    text: str


@dataclass
class Neg:
    of: Node


@dataclass
class Add:
    left: Node
    right: Node


@dataclass
class Mul:
    left: Node
    right: Node


@dataclass
class Call:
    name: str
    args: list[Node]


type Node = Num | Name | Neg | Add | Mul | Call


def made(depth: int, k: int) -> Node:
    if depth == 0:
        return Num(k) if k % 2 == 0 else Name(f"v{k}")
    match k % 4:
        case 0:
            return Neg(made(depth - 1, k + 1))
        case 1:
            return Add(made(depth - 1, k + 1), made(depth - 1, k + 2))
        case 2:
            return Mul(made(depth - 1, k + 3), made(depth - 1, k + 1))
        case _:
            return Call(f"f{k}", [made(depth - 1, k + i) for i in range(3)])


def size(node: Node) -> int:
    match node:
        case Num(n):
            return n
        case Name(text):
            return len(text)
        case Neg(of):
            return 1 + size(of)
        case Add(left, right) | Mul(left, right):
            return 1 + size(left) + size(right)
        case Call(name, args):
            return len(name) + sum([size(a) for a in args])


@dataclass
class Both:
    """The same object in a field of one class and in two of the union, before it and after it."""
    before: Node
    num: Num
    after: Node


def both(k: int) -> Both:
    num = Num(k)
    return Both(Neg(num), num, num)


kept = [made(6, k) for k in range(40)]
shared = [both(k) for k in range(2000)]
first = [size(node) for node in kept]
for turn in range(30):
    for k in range(40):
        made(5, k)
    # (an old object is given a new one: the field is written and read again)
    kept[turn] = Neg(kept[turn])
    shared[turn] = both(-turn)
print(sum(first), [size(node) - before for node, before in zip(kept, first)])
for b in shared:
    b.num.n += 1
print(sum([size(b.before) + size(b.after) for b in shared]), all([isinstance(b.after, Num) and b.after is b.num for b in shared]))
