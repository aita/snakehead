# SPDX-License-Identifier: MIT
"""pickle from typed code: what dumps() takes, and loads()' Any narrowed (tests/pickle_test.py reads damaged streams)."""
import pickle
from typing import Any

from snakehead.types import narrow


def main() -> None:
    names: list[Any] = ["a", 1.5, None, names_of(2)]
    table: dict[str, Any] = {"names": names, "pair": (1, "b"), "size": 7}
    stream = pickle.dumps(table)
    print(len(stream), stream)
    back = narrow(dict, pickle.loads(stream))
    for key, value in back.items():
        if isinstance(value, list):
            print(key, "a list of", len(value))
        elif isinstance(value, tuple):
            print(key, "a tuple of", len(value))
        elif isinstance(value, int):
            print(key, value + 1)
    print(pickle.dumps((1, "a", b"c"), protocol=2), pickle.dumps("text", 0))
    print(narrow(bytes, pickle.loads(bytearray(pickle.dumps(b"\x00\xff")))))
    for cut in (stream[:20], b"", b"\x80\x09."):
        try:
            pickle.loads(cut)
        except (pickle.UnpicklingError, EOFError, ValueError) as e:
            print(type(e).__name__, e)
    try:
        narrow(str, pickle.loads(pickle.dumps(5)))
    except TypeError as e:
        print(e)
    try:
        pickle.dumps(1, 9)
    except ValueError as e:
        print(e)


def names_of(n: int) -> list[Any]:
    out: list[Any] = []
    for i in range(n):
        out.append(f"name{i}")
    return out


main()
