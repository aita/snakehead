# expect: TypeError: pick() returned str, but the overload chosen for this call gives int
"""SPEC.md 4.3 row 12: an overloaded function whose implementation returns another type than the
overload chosen for the call gives (typing does not check it; CPython goes on with the str): a
catchable TypeError at the call (snakehead::overload_member)."""
from typing import overload


@overload
def pick(x: int) -> int: ...
@overload
def pick(x: str) -> str: ...
def pick(x: int | str) -> int | str:
    return "oops"


def main() -> None:
    try:
        print(pick(1) + 1)
    except TypeError as e:
        print("caught:", e)
    print(pick(2) + 2)


if __name__ == "__main__":
    main()
