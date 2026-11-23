"""Programs that once compiled to something other than what CPython does (found
by review), each a small function; the comments name what went wrong."""
from collections.abc import Callable, Iterator
from types import TracebackType

from snakehead import i32


class Stop(Exception):
    pass


class A:
    def name(self) -> str:
        return "A"


class B(A):
    def name(self) -> str:   # called through an A: a virtual function
        return "B"


def uses_later() -> int:
    return Later(4).twice()   # a class defined after its first use


class Later:
    def __init__(self, v: int) -> None:
        self.v = v

    def twice(self) -> int:
        return self.v * 2


def trace(label: str, v: int) -> int:
    print("eval", label)
    return v


def comment_ends_in_backslash(n: int) -> int:
    if n > 0:
        raise Stop()  # a comment ending in a backslash: C:\notes\
    return n


def else_after_jumps() -> None:
    for i in range(3):
        try:
            if i == 0:
                continue   # leaves the try: its else does not run
            if i == 2:
                break
        except Stop:
            pass
        else:
            print("else", i)


def literal_ints(c: bool) -> None:
    print(100000 * 100000, 65536 * 65536 + 1)   # not C++ int arithmetic
    print(-7 % 3, 7 % -3, (-7 if c else 1) % 3, (100000 if c else 1) * 100000)


def nested_same_counter() -> None:
    for i in range(3):
        for i in range(2):   # one Python variable for both loops
            pass
        print("i", i)


def chain_order() -> bool:
    return trace("first", 5) < trace("middle", 2) < trace("last", 3)


def aug_target_once(xs: list[int]) -> None:
    xs[trace("index", 1)] //= 3   # the index is evaluated once
    print(xs[0], xs[1], xs[2])


def range_bounds() -> int:
    s = 0
    for k in range(trace("start", 0), trace("stop", 3)):   # start before stop
        s += k
    return s


def generator_with_check(n: int) -> Iterator[int]:
    for i in range(n):
        if trace("check", i) >= 1:   # a temporary before a yield
            yield i


def shift(p: float, by: float) -> float:
    p = p + by   # assigning a parameter
    return p


def literal_choice(flag: bool) -> str:
    # a conditional of two str literals: was a const char*, compared by address
    word = "yes" if flag else "no"
    same = ("yes" if flag else "no") == "".join(["y", "es"])
    padded = (" on " if flag else " off ").strip() + "!"
    return f"{word} {same} {padded}"


class Plain:
    """A context manager whose __enter__ returns nothing (`with p:` did not compile)."""

    def __init__(self) -> None:
        self.depth = 0

    def __enter__(self) -> None:
        self.depth += 1

    def __exit__(self, t: type[BaseException] | None, e: BaseException | None, tb: TracebackType | None) -> None:
        self.depth -= 1


def narrowed_branch(b: B | None) -> str:
    # the condition narrows each branch of a conditional expression, as an if statement's
    return b.name() if b is not None else "none"


class Link:
    def __init__(self, n: int, prev: "Link | None") -> None:
        self.n = n
        self.prev = prev


def field_or_local(head: Link, fresh: bool) -> int:
    # a field (a member<T>) and a local in one conditional were ambiguous in C++
    other = Link(9, None)
    pick = other if fresh else head.prev
    return pick.n if pick is not None else -1


def with_plain() -> int:
    p = Plain()
    with p:
        inside = p.depth
    return inside * 10 + p.depth


def main() -> None:
    print(B().name(), uses_later())
    print(narrowed_branch(B()), narrowed_branch(None), with_plain())
    chain = Link(2, Link(1, None))
    print(field_or_local(chain, True), field_or_local(chain, False))
    try:
        comment_ends_in_backslash(1)
    except Stop:
        print("caught")
    else_after_jumps()
    literal_ints(True)
    nested_same_counter()
    print(chain_order())
    aug_target_once([3, 9, 27])
    print(range_bounds())
    for g in generator_with_check(3):
        print("yield", g)
    print(shift(1.5, 2.0), "a\0b")
    print(literal_choice(True), literal_choice(False))
    checked_once()
    print(Grabber().grab(Runner()))
    relay = Relay(lambda x: x * 2, 4)
    print(relay.y, relay.z)


def apply_int(f: Callable[[int], int], x: int) -> int:
    return f(x)


class Bag:
    def __init__(self, n: int) -> None:
        self.n = n

    def items(self) -> list[int]:
        return [self.n, self.n + 1]


def checked_once() -> None:
    # an operand of |, the first element of a literal and the object of a view in a for loop
    # were checked twice: each lambda in them became two C++ structs of one name (and a chain
    # of | took exponential time)
    y = apply_int(lambda v: v + 1, 3) | 4
    xs = [apply_int(lambda v: v * 2, 5), 1]
    d = {apply_int(lambda v: v - 1, 3): apply_int(lambda v: v * 3, 2)}
    s = {apply_int(lambda v: v + 7, 0)}
    total = 0
    for k, v in {apply_int(lambda v: v, 1): 2}.items():
        total += k + v
    for n in Bag(apply_int(lambda v: v * 10, 1)).items():
        total += n
    a = 1
    many = a | a | a | a | a | a | a | a | a | a | a | a | a | a | a | a | a | a | a | a | a | a | a | a | a | a | a | a | a | a
    print(y, xs, d, sorted(s), total, many)


class Grabber:
    def grab(self, r: "Runner") -> int:
        # a bound method of a class defined later: this method moves out of line
        f: Callable[[], int] = r.run
        return f()


class Runner:
    def run(self) -> int:
        return 1


class Relay:
    def __init__(self, cb: Callable[[int], int], v: int) -> None:
        # a check (i32) inside a call of a function value: the field is set in the body, not
        # in a member initialiser
        self.cb = cb
        self.y = cb(i32(v))
        self.z = self.cb(3)


if __name__ == "__main__":
    main()
