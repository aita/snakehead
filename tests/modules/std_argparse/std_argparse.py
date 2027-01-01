# snakehead: mode=python
"""argparse from dynamic code: the actions, groups, subcommands, help and errors, and values handed to typed code
(std_argparse_typed.py)."""

import argparse
import os
import sys

from std_argparse_typed import report

os.environ["COLUMNS"] = "80"


def show(p, argv):
    try:
        args = p.parse_args(argv)
        print(args)
    except SystemExit as e:
        print("exit", e.code)
    except argparse.ArgumentError as e:
        print("AE", e)


def build():
    p = argparse.ArgumentParser(prog="p", description="A test program with a rather long description that has to be wrapped over more than one line of the help output.",
                                epilog="The end.", exit_on_error=True)
    p.add_argument("--version", action="version", version="%(prog)s 1.0")
    p.add_argument("-v", "--verbose", action="count", default=0)
    p.add_argument("-q", action="store_false", dest="loud")
    p.add_argument("-c", action="store_const", const=42)
    p.add_argument("-a", "--add", action="append", type=int, metavar="N", help="add %(metavar)s (%(type)s)")
    p.add_argument("-k", action="append_const", const="k", dest="ks")
    p.add_argument("-e", "--ext", nargs="+", action="extend")
    p.add_argument("--flag", action=argparse.BooleanOptionalAction, default=None, help="a flag")
    g = p.add_argument_group("group", "a group of options")
    g.add_argument("-m", "--mode", choices=["fast", "slow"], default="fast", help="one of %(choices)s [%(default)s]")
    g.add_argument("-p", "--pair", nargs=2, metavar=("A", "B"))
    x = p.add_mutually_exclusive_group()
    x.add_argument("--yes", action="store_true")
    x.add_argument("--no", action="store_true")
    p.add_argument("input", help="the input file")
    p.add_argument("output", nargs="?", default="-", help="output")
    p.add_argument("rest", nargs="*")
    p.set_defaults(extra=1.5)
    return p


p = build()
p.print_help()
for argv in [["in"], ["-vvv", "-q", "in", "out", "a", "b"], ["-c", "-a", "1", "-a2", "--add=3", "-kk", "in"], ["-e", "a", "b", "-e", "c", "--", "-in"],
             ["--flag", "in"], ["--no-flag", "in"], ["-m", "slow", "-p", "1", "2", "in"], ["--mo", "slow", "in"], ["--yes", "--no", "in"],
             ["-m", "bad", "in"], ["-a", "x", "in"], [], ["--nope", "in"], ["--version"], ["-h"], ["--ad", "4", "in"], ["-qm", "slow", "in"],
             ["--mode=slow", "--", "--yes"], ["in", "--verbose", "--verbose", "out"], ["-p", "1", "in"]]:
    print(">", argv)
    sys.stdout.flush()
    show(p, argv)

s = argparse.ArgumentParser(prog="git", formatter_class=argparse.ArgumentDefaultsHelpFormatter)
s.add_argument("--dir", default=".", help="where")
subs = s.add_subparsers(title="commands", dest="command", required=True)
c = subs.add_parser("commit", aliases=["ci"], help="record changes", description="Record.")
c.add_argument("-m", "--message", required=True, help="the message")
c.set_defaults(func=len)
lg = subs.add_parser("log", help="show")
lg.add_argument("-n", type=int, default=10, help="count")
s.print_help()
c.print_help()
for argv in [["commit", "-m", "x"], ["ci", "-mfix"], ["log", "-n", "3"], ["--dir", "d", "log"], ["commit"], [], ["nothing"]]:
    print(">", argv)
    sys.stdout.flush()
    show(s, argv)
known, rest = p.parse_known_args(["--zzz", "in", "--w=1"])
print(known.input, rest)
r = argparse.ArgumentParser(prog="r", formatter_class=argparse.RawDescriptionHelpFormatter, description="  keep\n    this", add_help=False,
                            prefix_chars="-+", allow_abbrev=False)
r.add_argument("+x", action="store_true")
r.add_argument("--long-name")
r.print_help()
show(r, ["+x", "--long-name", "v"])
show(r, ["--long", "v"])
ns = argparse.Namespace(a=1, b="x")
print(ns, ns == argparse.Namespace(b="x", a=1), "a" in ns)
try:
    argparse.ArgumentParser(exit_on_error=False).parse_args(["--bad"])
except argparse.ArgumentError as e:
    print("AE", e)
except SystemExit:
    print("SE")
q = argparse.ArgumentParser(prog="q", exit_on_error=False)
q.add_argument("-n", type=int)
try:
    q.parse_args(["-n", "z"])
except argparse.ArgumentError as e:
    print("AE", e)


def even(text):
    n = int(text)
    if n % 2:
        raise argparse.ArgumentTypeError("%r is odd" % text)
    return n


q.add_argument("e", type=even)
show(q, ["4"])
show(q, ["3"])
report(["x", "y", "--num=7", "-v"])
