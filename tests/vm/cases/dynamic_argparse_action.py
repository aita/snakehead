# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""A class of the program below one of argparse's, whose code computes names of its attributes and calls its methods by theirs."""
import argparse


class Keep(argparse.Action):
    seen = 0

    def __init__(self, option_strings, dest, extra=3, **kwargs):
        super().__init__(option_strings, dest, **kwargs)
        self.extra = extra
        self.count = 0

    def __call__(self, parser, namespace, values, option_string=None):
        self.count += 1
        Keep.seen += self.extra
        old = getattr(namespace, self.dest, None) or []
        setattr(namespace, self.dest, old + [values])


class Lines(argparse.HelpFormatter):
    def _split_lines(self, text, width):
        return ["<" + text + ">"]


class Alone:
    """Nothing of it comes to a library, though its names are argparse's."""

    def __init__(self, name, default):
        self.name = name
        self.default = default

    def add(self, x):
        self.default += x
        return self.default


p = argparse.ArgumentParser(prog="p", formatter_class=Lines)
p.add_argument("--keep", action=Keep, extra=5, help="kept")
args = p.parse_args(["--keep", "k1", "--keep", "k2"])
print(args.keep, Keep.seen, "<kept>" in p.format_help())
a = Alone("x", 2)
print(a.add(3), a.add(4), a.name, a.default)
