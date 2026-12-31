# SPDX-License-Identifier: MIT
import importlib
import sys


def main() -> None:
    sys.path.append(sys.argv[1])
    m = importlib.import_module("changing")
    for r in m.run(60):
        print(r)


main()
