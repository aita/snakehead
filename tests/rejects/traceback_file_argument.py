# error: 7:25: traceback.print_exc's file argument is not supported by Snakehead yet (SPEC.md 4.2): it writes to sys.stderr
import sys
import traceback


def main() -> None:
    traceback.print_exc(file=sys.stderr)


if __name__ == "__main__":
    main()
