# SPDX-License-Identifier: MIT
# snakehead: mode=python
# argparse stores into the program's own object, by a method that is asked for by its name (docs/design/flow-types.md, 3).
import argparse


def show(x):
    print(repr(x), type(x).__name__)


class NS:
    def __init__(self):
        self.n = 1
        self.m = None


def parser():
    p = argparse.ArgumentParser(prog="x")
    p.add_argument("--n")
    return p


ns = NS()
getattr(parser(), "parse_args")(["--n", "ab"], ns)
show(ns.n)
