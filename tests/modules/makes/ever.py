# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""is_type() and narrow() of snakehead.types go by all that a list ever held, not by what is in it now (docs/design/list-item-types.md)."""
import json

import lib
from snakehead.types import is_type, narrow


def main():
    xs = json.loads("[1, 2]")
    xs.append("a")
    print(is_type(xs, list[int]), is_type(xs, list[int | str]))
    xs.pop()
    print(xs, is_type(xs, list[int]), is_type(xs, list[int | str]), is_type(xs, list[str]), is_type(list(xs), list[int]))
    try:
        print(narrow(list[int], xs))
    except TypeError as e:
        print(f"TypeError: {e}")
    print(lib.look(xs), lib.look(xs[:]), xs)
    fs = json.loads("[1, 2.5]")
    del fs[0]
    print(fs, is_type(fs, list[float]), is_type(fs, list[int | float]))
    shapes = [lib.Circle(), lib.Shape()]
    shapes.pop()
    print(is_type(shapes, list[lib.Circle]), is_type(shapes, list[lib.Shape]))
    none = [1, None]
    none.remove(None)
    print(is_type(none, list[int]), is_type(none, list[int | None]))
    empty = [1]
    empty.clear()
    print(is_type(empty, list[int]), is_type(empty, list[str]), is_type([], list[str]))
    rows = [["a", 1]]
    rows[0].remove("a")
    print(is_type(rows, list[list[int]]))


if __name__ == "__main__":
    main()
