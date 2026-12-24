# The program's own exception classes in the raise sets (formal/theories/Syntax.v, XClass): an object of
# the class or of one below it, caught by a clause that names it, a class above it, or a built-in base;
# not by one that names only a class below it.


class Refused(ValueError):
    def __init__(self, code: int) -> None:
        super().__init__(code)
        self.code = code


class Late(Refused):
    pass


class Other(Exception):
    pass


def refuse(n: int) -> int:
    if n < 0:
        raise Refused(n)
    if n == 0:
        raise Late(n)
    return n


def by_class(n: int) -> int:
    try:
        return refuse(n)
    except Refused as e:
        return e.code * 10


def by_base(n: int) -> int:
    try:
        return refuse(n)
    except ValueError:
        return -1


def by_subclass(n: int) -> int:  # lets a Refused through
    try:
        return refuse(n)
    except Late:
        return -2


def by_other(n: int) -> int:  # lets both through
    try:
        return refuse(n)
    except Other:
        return -3


def turned(n: int) -> int:  # an Other in place of what it catches
    try:
        return refuse(n)
    except Refused as e:
        raise Other("turned") from e


def again(n: int) -> int:  # raised again
    try:
        return refuse(n)
    except Refused:
        print("again")
        raise


def main() -> None:
    print(by_class(-2), by_class(0), by_class(3), by_base(-2), by_base(0), by_subclass(0))
    for f in (by_subclass, by_other, turned, again):
        try:
            print(f(-5))
        except Refused as e:
            print("Refused", e.code)
        except Other as e:
            print("Other", e, repr(e.__cause__))


main()
