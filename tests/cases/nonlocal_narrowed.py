"""A local narrowed by `is not None` (or isinstance()) that a nested function sets to None through
`nonlocal` (Python's typing does not see the call): read again where it is used, so that an
attribute read is CPython's AttributeError, catchable. The read of the second loop iteration
comes before the nested def in source order: the local is a cell from its declaration.
An `except ... as e` target is a cell from the handler's start when a nested function writes it
with `nonlocal`, so the read before that def is checked too."""


class Node:
    def __init__(self, v: int) -> None:
        self.v = v


class Big(Node):
    def __init__(self, v: int) -> None:
        super().__init__(v)
        self.w = v * 2


class AppError(Exception):
    def __init__(self, v: int) -> None:
        super().__init__(v)
        self.v = v


class BigError(AppError):
    def __init__(self, v: int) -> None:
        super().__init__(v)
        self.w = v * 2


def none_again() -> None:
    n: Node | None = Node(1)

    def clear() -> None:
        nonlocal n
        n = None

    if n is not None:
        print(n.v)
        clear()
        try:
            print(n.v)
        except AttributeError as e:
            print("AttributeError:", e)


def subclass_again() -> None:
    m: Node | None = Big(2)

    def clear() -> None:
        nonlocal m
        m = None

    if isinstance(m, Big):
        print(m.w)
        clear()
        try:
            print(m.w)
        except AttributeError as e:
            print("AttributeError:", e)


def union_again() -> None:
    u: int | str = 3

    def change() -> None:
        nonlocal u
        u = "three"

    if isinstance(u, int):
        print(u + 1)
        change()
    print(u)


def loop_before_def() -> None:
    n: Node | None = Node(3)
    if n is not None:
        i = 0
        while i < 2:
            try:
                print(n.v)
            except AttributeError as e:
                print("AttributeError:", e)
            def clear() -> None:
                nonlocal n
                n = None
            clear()
            i += 1


def loop_before_def_subclass() -> None:
    m: Node | None = Big(4)
    if isinstance(m, Big):
        i = 0
        while i < 2:
            try:
                print(m.w)
            except AttributeError as e:
                print("AttributeError:", e)
            def clear() -> None:
                nonlocal m
                m = None
            clear()
            i += 1


def handler_before_def() -> None:
    try:
        raise BigError(1)
    except AppError as e:
        if isinstance(e, BigError):
            print(e.w)

            def clear() -> None:
                nonlocal e
                e = AppError(2)

            clear()
            # CPython raises AttributeError, snakehead's checked read a TypeError (SPEC.md 4.3
            # row 10): an exception either way, not the unchecked static_cast's wrong class
            try:
                print(e.w)
            except (AttributeError, TypeError):
                print("caught")


def handler_loop_before_def() -> None:
    try:
        raise BigError(3)
    except AppError as e:
        if isinstance(e, BigError):
            i = 0
            while i < 2:
                try:
                    print(e.w)
                except (AttributeError, TypeError):
                    print("caught")
                def clear() -> None:
                    nonlocal e
                    e = AppError(4)
                clear()
                i += 1


def main() -> None:
    none_again()
    subclass_again()
    union_again()
    loop_before_def()
    loop_before_def_subclass()
    handler_before_def()
    handler_loop_before_def()


if __name__ == "__main__":
    main()
