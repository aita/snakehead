# expect: TypeError: SystemExit.code holds a bool, which int | str | None (typeshed's sys._ExitCode) cannot hold here
"""SystemExit.code holding a bool (C6, SPEC.md 4.2): typeshed types it int | str | None, which
compiled code holds as such; a bool (or a float, or the tuple of several arguments) is a TypeError
where it is read, where CPython gives the value back."""
import sys


def main() -> None:
    try:
        sys.exit(True)
    except SystemExit as e:
        print(e.code)


main()
