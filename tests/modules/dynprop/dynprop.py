# Typed code and dynamic code store to a property of a dynamic module's class; a tuple in an Any, narrowed by
# isinstance(); a function in an Any field of such a class.
from typing import Any

import box


def shown(v: Any) -> str:
    if isinstance(v, tuple):
        out = [f"{len(v)}"]
        for i in range(len(v)):
            x = v[i]
            if isinstance(x, int):
                out.append(f"int {x}")
            elif isinstance(x, str):
                out.append(f"str {x}")
        return " ".join(out) + (" " + str(len(v[1:3])) if len(v) > 1 else "")
    if isinstance(v, list):
        return "list"
    return "none"


def member(v: tuple[Any, ...] | str | None) -> str:
    if isinstance(v, tuple):
        return f"tuple of {len(v)}"
    return "no tuple"


def packed(*xs: Any) -> tuple[Any, ...]:
    return xs


def twice(n: int) -> int:
    return 2 * n


def stores(b: box.Box) -> None:
    b.level = "one"
    print(b.level, b.stores)
    b.level = None
    print(b.level, b.stores)
    box.store(b, "two")
    box.by_name(b, "level", "three")
    print(b.level, b.stores)
    for turn in range(4):
        try:
            if turn == 0:
                b.level = "bad"
            elif turn == 1:
                box.store(b, "bad")
            elif turn == 2:
                box.by_name(b, "fixed", 1)
            else:
                box.by_name(b, "fixed", "x")
            print("no error")
        except ValueError as e:
            print("ValueError", e)
        except AttributeError as e:
            print("AttributeError", e)
    print(b.level, b.stores, b.fixed)


def main() -> None:
    stores(box.Box())
    stores(box.Loud())
    for n in range(4):
        print(shown(box.row(n)), shown(box.other(n)))
    print(member(packed(1, "x")), member("text"), member(None))
    b = box.Box()
    b.anything = twice
    b.anything = lambda x: x
    b.anything = box.Loud
    b.anything = [(1, "a"), (2, "b")]
    held = b.anything
    if isinstance(held, list):
        print(shown(held[1]))
    v = box.row(2)
    if isinstance(v, tuple):
        try:
            print(shown(v[2]))
        except IndexError as e:
            print(e)


if __name__ == "__main__":
    main()
