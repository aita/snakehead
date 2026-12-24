# error: 7:17: sys.stdin: this build has no files
"""sys.stdin in a build without files."""
import sys


def main() -> None:
    for line in sys.stdin:
        print(line)


if __name__ == "__main__":
    main()
