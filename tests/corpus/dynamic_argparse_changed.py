# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""A program that changes what its parser's arguments say, where the compiler does not follow it: what parse_args() gives is what CPython's gives."""
import argparse


def joined(*parts):
    return "".join(parts)


def changed():
    """A default that is changed later, by what may be anything."""
    p = argparse.ArgumentParser(prog="c")
    p.add_argument("--late", type=int, default=1)
    for action in [x for x in [p.add_argument("--other", type=int, default=2)]]:
        action.default = "text"
        action.type = str
    args = p.parse_args([])
    args.late = args.late + 0.5
    print(args.late, args.other)


def by_name():
    p = argparse.ArgumentParser(prog="n")
    p.add_argument("--count", type=int, default=1)
    args = p.parse_args(["--count", "3"])
    print(args.count + 1)
    setattr(args, joined("co", "unt"), "text")
    print(args.count + "!")
    vars(args)["count"] = [1]
    print(args.count + [2])


def own_error():
    p = argparse.ArgumentParser(prog="e")
    p.add_argument("--count", type=int, required=True)
    p.error = lambda message: print("goes on:", message)
    args = p.parse_args([])
    print(args.count)


changed()
by_name()
own_error()
