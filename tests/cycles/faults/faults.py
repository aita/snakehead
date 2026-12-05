"""An exception raised in a generic function of each module of an import cycle (PR 4b): their
C++ is inline in the cycle's unit, whose source map has a section per module, so the traceback
names each module's own line."""
import sys

import fa


def main() -> None:
    which = sys.argv[1] if len(sys.argv) > 1 else "a"
    if which == "a":
        print(fa.pick_a([1, 2], 5))
    else:
        print(fa.via_b(5))


if __name__ == "__main__":
    main()
