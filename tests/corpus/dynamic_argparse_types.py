# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""What parse_args() gives has the types that add_argument() says: type, default, action, const, nargs; subcommands and set_defaults() beside them
(docs/design/flow-types.md, 22). What is stored into the result counts too."""
import argparse


def positive(text):
    n = int(text)
    if n < 0:
        raise ValueError(text)
    return n


def work(count, scale, name, loud, limit):
    total = 0.0
    for i in range(count):
        total += i * scale
    if limit is not None:
        total += limit
    return (name.upper() if loud else name), total


def levels(verbose, mode, colour):
    return verbose + 1, mode, "colour" if colour else "plain"


class Frame:
    """Its field has the name of an argument, and another type."""

    def __init__(self, scale):
        self.count = scale * 1.5
        self.name = [scale]

    def area(self):
        return self.count * 2


def told(args):
    print(args.count, args.name, Frame(args.scale).area())


def options():
    p = argparse.ArgumentParser(prog="p")
    p.add_argument("-n", "--count", type=int, default=10)
    p.add_argument("--scale", type=float, default="0.5")
    p.add_argument("--name", default="abc")
    p.add_argument("--loud", action="store_true")
    p.add_argument("--limit", type=positive)
    group = p.add_argument_group("output")
    group.add_argument("-v", "--verbose", action="count", default=0)
    group.add_argument("--fast", dest="mode", action="store_const", const="fast", default="slow")
    group.add_argument("--colour", action=argparse.BooleanOptionalAction, default=True)
    p.add_argument("file", nargs="?")
    p.add_argument("--all", nargs="*", type=int, default=[7])
    return p


def run(argv):
    args = options().parse_args(argv)
    print(work(args.count, args.scale, args.name, args.loud, args.limit))
    told(args)
    print(levels(args.verbose, args.mode, args.colour), args.file, args.all)
    return args


def commands(argv):
    p = argparse.ArgumentParser(prog="tool")
    p.add_argument("--size", type=int, required=True)
    subs = p.add_subparsers(dest="command")
    add = subs.add_parser("add")
    add.add_argument("what", type=int)
    add.set_defaults(size=3, weight="heavy")
    subs.add_parser("list")
    args = p.parse_args(argv)
    print(args.command, args.size * 2, getattr(args, "what", None), getattr(args, "weight", 1.5))


def main():
    run([])
    args = run(["--count", "4", "--scale", "3", "--name", "q", "--loud", "--limit", "4", "-vv", "--fast", "--no-colour", "f", "--all", "1", "2"])
    args.more = "many"
    print(args.more, sorted(vars(args)), [k for k, v in vars(args).items() if v is None])
    commands(["--size", "5", "add", "6"])
    commands(["--size", "5", "list"])
    commands(["--size", "5"])
    try:
        run(["--limit", "-3"])
    except SystemExit as e:
        print("exit", e.code)


main()
