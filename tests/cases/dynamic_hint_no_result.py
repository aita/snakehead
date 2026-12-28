# snakehead: dynamic
"""`-> T` of a function that never gives a value: CPython reads no hint, and the call gives None."""
import argparse


def parsed(args) -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(prog="p")
    parser.add_argument("--n", type=int, default=1)
    print(parser.parse_args(args).n)


class Counter:
    def __init__(self):
        self.count = 0

    def bump(self, by) -> int:
        if by:
            self.count += by


print(parsed(["--n", "3"]), parsed([]))
c = Counter()
print(c.bump(2), c.bump(0), c.count)
