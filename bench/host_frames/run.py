# SPDX-License-Identifier: MIT
"""A load under CPython (drive.inc is the compiled host): the same calls and output.

    python run.py LOAD FRAMES
"""
import importlib
import sys


def main() -> None:
    load = importlib.import_module(sys.argv[1])
    world = load.setup()
    for _ in range(int(sys.argv[2])):
        load.frame(world)
    print(load.report(world))


if __name__ == "__main__":
    main()
