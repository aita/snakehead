"""Checks caught where they raise, in a package's modules (PR 4c): pc.b's top calls a
function whose `from pc.a import LIMIT` runs while pc.a is still at its import of pc.b, and one
reading a.LIMIT; each catches CPython's error (ImportError, AttributeError) and goes on. Once
pc.a has run, the same calls read LIMIT."""
import pc.a
from pc import b


def main() -> None:
    print("main", pc.a.LIMIT, b.load(), b.read())


if __name__ == "__main__":
    main()
