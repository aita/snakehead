"""An uncaught SystemExit with a str code (C6, SPEC.md 4.2): CPython writes the str to stderr
and ends with status 1, with no traceback; the finally clauses on the way out run."""
import sys


def main() -> None:
    try:
        print("start")
        sys.exit("fatal: no input")
    finally:
        print("cleanup")


main()
