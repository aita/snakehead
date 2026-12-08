# error: 8:11: get() with one argument of a dict whose values are Any is not supported yet
"""d.get(k) of dict[str, Any]: an Any value has no union with None here."""
from typing import Any


def main() -> None:
    d: dict[str, Any] = {"a": 1}
    print(d.get("a"))


if __name__ == "__main__":
    main()
