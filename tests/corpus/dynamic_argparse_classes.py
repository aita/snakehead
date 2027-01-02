# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""Classes of a program that imports argparse, whose code stores and reads attributes by names that it computes: those of
objects that it is never given keep their types, and those of the objects that it is given stay right."""
import argparse
import copy


class Packet:
    def __init__(self, link, count):
        self.link = link
        self.count = count
        self.data = [0] * 3

    def chain(self, other):
        self.link = other
        return self

    def total(self):
        n, p = 0, self
        while p is not None:
            n += p.count + sum(p.data)
            p = p.link
        return n


class Size:
    """Made by argparse, from a text."""

    def __init__(self, text):
        self.text = text
        self.parts = [int(x) for x in text.split("x")]

    def area(self):
        return self.parts[0] * self.parts[1]


class Level:
    """Given to argparse as a default, and copied."""

    def __init__(self, count):
        self.count = count
        self.seen = [count]


class Settings:
    """Copied by copy, and never argparse's."""

    def __init__(self, count, names):
        self.count = count
        self.names = names
        self.inner = Level(count + 1)


def work(rounds):
    p = None
    for i in range(rounds):
        p = Packet(p, i).chain(p)
        p.data[i % 3] += i
    return p.total()


def main():
    parser = argparse.ArgumentParser(prog="p")
    parser.add_argument("--count", type=int, default=3)
    parser.add_argument("--link", default="none")
    parser.add_argument("--size", type=Size, default=Size("2x3"))
    parser.add_argument("--level", default=Level(4))
    parser.add_argument("--data", action="append", default=[Level(5)])
    args = parser.parse_args(["--size", "4x5", "--data", "more", "--count", "7"])
    print(work(args.count), args.link, args.size.area(), args.size.parts, args.size.text)
    print(args.level.count, args.level.seen, len(args.data), args.data[0].seen, args.data[1])
    args.level.seen.append("text")
    args.level.count = "nine"
    print(args.level.count, args.level.seen)
    print(args.count, getattr(args, "count"), sorted(vars(args)))
    was = Settings(1, ["a"])
    now = copy.copy(was)
    deep = copy.deepcopy(was)
    now.names.append("b")
    now.count = 2
    deep.names.append("c")
    deep.inner.seen.append(8)
    print(was.count, was.names, was.inner.seen, now.count, now.names is was.names, deep.names, deep.inner.seen)


main()
