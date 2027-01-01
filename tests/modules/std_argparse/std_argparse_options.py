# snakehead: mode=python
import argparse
from typing import Any


def options(argv: list[str]) -> dict[str, Any]:
    parser = argparse.ArgumentParser(prog="tool", description="Count things.")
    parser.add_argument("files", nargs="*", default=["a"])
    parser.add_argument("-n", "--num", type=int, default=3)
    parser.add_argument("-v", "--verbose", action="store_true")
    args = parser.parse_args(argv)
    found = {}
    for name, value in vars(args).items():
        found[name] = value
    return found
