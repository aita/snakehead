"""What may run code of the program between a test of a module variable and a read of it, one
function each: the read is checked again (CPython raises AttributeError); in the last two nothing
runs."""

from collections.abc import Callable, Iterator
from enum import Enum
from types import TracebackType


def clear() -> None:
    global cur
    cur = None


class Mode(Enum):
    FAST = 1

    def __str__(self) -> str:
        clear()
        return "fast"

    def __repr__(self) -> str:
        clear()
        return "FAST"

    @property
    def rank(self) -> int:
        clear()
        return 1


class Bag:
    def __iter__(self) -> Iterator[int]:
        clear()
        return iter([1])

    def __len__(self) -> int:
        clear()
        return 1

    def __getitem__(self, i: int) -> int:
        clear()
        return i

    def __contains__(self, x: object) -> bool:
        clear()
        return True

    def __eq__(self, o: object) -> bool:
        clear()
        return True

    def __bool__(self) -> bool:
        clear()
        return True

    @property
    def q(self) -> int:
        return 1

    @q.setter
    def q(self, v: int) -> None:
        clear()


class Sized:
    def __len__(self) -> int:
        clear()
        return 1


class Shown:
    def __str__(self) -> str:
        clear()
        return "s"


class Clearing:
    def __init__(self) -> None:
        clear()

    @classmethod
    def make(cls, w: int) -> int:
        global cur
        cur = N(5)
        if cur is not None:
            c = (cls(), cur.k)
            return c[1]
        return w

    def __enter__(self) -> None:
        clear()

    def __exit__(
        self,
        t: type[BaseException] | None,
        e: BaseException | None,
        tb: TracebackType | None,
    ) -> None:
        pass


class N:
    def __init__(self, k: int) -> None:
        self.k = k

    @property
    def p(self) -> int:
        clear()
        return 1


def add(a: int, b: int) -> int:
    return a + b


cur: N | None = None
bag = Bag()
sized = Sized()
shown = Shown()


def truth_if(w: int) -> int:
    global cur
    cur = N(5)
    if cur is not None:
        if bag:
            return cur.k
    return 0


def truth_not(w: int) -> int:
    global cur
    cur = N(5)
    if cur is not None:
        if not bag:
            return 0
        return cur.k
    return 0


def truth_and(w: int) -> int:
    global cur
    cur = N(5)
    if cur is not None:
        if bag and True:
            return cur.k
    return 0


def truth_and_read(w: int) -> int:
    global cur
    cur = N(5)
    if cur is not None:
        if bag and cur.k > 0:
            return 1
    return 0


def truth_or(w: int) -> int:
    global cur
    cur = N(5)
    if cur is not None:
        if bag or True:
            return cur.k
    return 0


def truth_pass(w: int) -> int:
    global cur
    cur = N(5)
    if cur is not None:
        if bag:
            pass
        return cur.k
    return 0


def truth_ifexp(w: int) -> int:
    global cur
    cur = N(5)
    if cur is not None:
        return cur.k if bag else 0
    return 0


def truth_while(w: int) -> int:
    global cur
    cur = N(5)
    if cur is not None:
        while bag:
            return cur.k
    return 0


def truth_guard(w: int) -> int:
    global cur
    cur = N(5)
    if cur is not None:
        match w:
            case _ if bag:
                return cur.k
    return 0


def truth_assert(w: int) -> int:
    global cur
    cur = N(5)
    if cur is not None:
        assert bag
        return cur.k
    return 0


def truth_len(w: int) -> int:
    global cur
    cur = N(5)
    if cur is not None:
        if sized:
            return cur.k
    return 0


def truth_bool(w: int) -> int:
    global cur
    cur = N(5)
    if cur is not None:
        t = bool(bag)
        return cur.k + t
    return 0


def length(w: int) -> int:
    global cur
    cur = N(5)
    if cur is not None:
        return len(bag) + cur.k
    return 0


def index(w: int) -> int:
    global cur
    cur = N(5)
    if cur is not None:
        return bag[0] + cur.k
    return 0


def equal(w: int) -> int:
    global cur
    cur = N(5)
    if cur is not None:
        return (1 if bag == bag else 0) + cur.k
    return 0


def contains(w: int) -> int:
    global cur
    cur = N(5)
    if cur is not None:
        return (1 if 3 in bag else 0) + cur.k
    return 0


def loop(w: int) -> int:
    global cur
    cur = N(5)
    if cur is not None:
        for x in bag:
            return cur.k + x
    return 0


def loop_later(w: int) -> int:
    global cur
    cur = N(5)
    if cur is not None:
        t = 0
        for i in range(3):
            t += cur.k
            if i == 1:
                clear()
        return t
    return 0


def loop_while(w: int) -> int:
    global cur
    cur = N(5)
    if cur is not None:
        i = 0
        while i < 3:
            i += cur.k
            clear()
        return i
    return 0


def biggest(w: int) -> int:
    global cur
    cur = N(5)
    if cur is not None:
        return max(len(bag), cur.k)
    return 0


def pair(w: int) -> int:
    global cur
    cur = N(5)
    if cur is not None:
        t = (len(bag), cur.k)
        return t[1]
    return 0


def text(w: int) -> int:
    global cur
    cur = N(5)
    if cur is not None:
        s = f"{shown}"
        return cur.k + len(s)
    return 0


def text_same(w: int) -> int:
    global cur
    cur = N(5)
    if cur is not None:
        s = f"{shown}{cur.k}"
        return len(s)
    return 0


def printed(w: int) -> int:
    global cur
    cur = N(5)
    if cur is not None:
        print(shown, cur.k)
        return 0
    return 0


def enum_text(w: int) -> int:
    global cur
    cur = N(5)
    if cur is not None:
        s = str(Mode.FAST)
        return cur.k + len(s)
    return 0


def enum_format(w: int) -> int:
    global cur
    cur = N(5)
    if cur is not None:
        s = f"{Mode.FAST}"
        return cur.k + len(s)
    return 0


def enum_same(w: int) -> int:
    global cur
    cur = N(5)
    if cur is not None:
        return len(str(Mode.FAST)) + cur.k
    return 0


def enum_property(w: int) -> int:
    global cur
    cur = N(5)
    if cur is not None:
        return Mode.FAST.rank + cur.k
    return 0


def enum_property_before(w: int) -> int:
    global cur
    cur = N(5)
    if cur is not None:
        t = Mode.FAST.rank
        return cur.k + t
    return 0


def enum_repr(w: int) -> int:
    global cur
    cur = N(5)
    if cur is not None:
        s = repr(Mode.FAST)
        return cur.k + len(s)
    return 0


def getter(w: int) -> int:
    global cur
    cur = N(5)
    if cur is not None:
        return cur.p + cur.k
    return 0


def getter_before(w: int) -> int:
    global cur
    cur = N(5)
    if cur is not None:
        t = cur.p
        return t + cur.k
    return 0


def setter(w: int) -> int:
    global cur
    cur = N(5)
    if cur is not None:
        bag.q = 3
        return cur.k
    return 0


def made(w: int) -> int:
    global cur
    cur = N(5)
    if cur is not None:
        n = Clearing()
        return cur.k
    return 0


def class_made(w: int) -> int:
    global cur
    cur = N(5)
    if cur is not None:
        return Clearing.make(1)
    return 0


def lambda_later(w: int) -> int:
    global cur
    cur = N(5)
    if cur is not None:
        f: Callable[[], int] = lambda: 1 if cur is None else cur.k
        clear()
        return f() + cur.k
    return 0


def handler(w: int) -> int:
    global cur
    cur = N(5)
    if cur is not None:
        try:
            clear()
            raise ValueError("x")
        except ValueError:
            return cur.k
    return 0


def final(w: int) -> int:
    global cur
    cur = N(5)
    if cur is not None:
        try:
            clear()
        finally:
            print(cur.k)
        return 0
    return 0


def with_(w: int) -> int:
    global cur
    cur = N(5)
    if cur is not None:
        with Clearing():
            return cur.k
    return 0


def else_(w: int) -> int:
    global cur
    cur = N(5)
    if cur is not None:
        if w > 100:
            clear()
        else:
            clear()
        return cur.k
    return 0


def elif_(w: int) -> int:
    global cur
    cur = N(5)
    if cur is not None:
        if w > 100:
            return 1
        elif bag:
            return cur.k
    return 0


def argument(w: int) -> int:
    global cur
    cur = N(5)
    if cur is not None:
        return add(len(bag), cur.k)
    return 0


def augmented(w: int) -> int:
    global cur
    cur = N(5)
    if cur is not None:
        t = 1
        t += len(bag)
        t += cur.k
        return t
    return 0


def comprehension(w: int) -> int:
    global cur
    cur = N(5)
    if cur is not None:
        return sum([x for x in bag]) + cur.k
    return 0


def kept(w: int) -> int:
    global cur
    cur = N(5)
    if cur is not None:
        a = 1 + 2
        b = a < 3 or cur.k > 4
        if b and w >= 0:
            a += cur.k
        return a + cur.k
    return 0


def kept_text(w: int) -> int:
    global cur
    cur = N(5)
    if cur is not None:
        s = "a" + "b"
        return len(s + str(cur.k))
    return 0


for f in [
    truth_if,
    truth_not,
    truth_and,
    truth_and_read,
    truth_or,
    truth_pass,
    truth_ifexp,
    truth_while,
    truth_guard,
    truth_assert,
    truth_len,
    truth_bool,
    length,
    index,
    equal,
    contains,
    loop,
    loop_later,
    loop_while,
    biggest,
    pair,
    text,
    text_same,
    printed,
    enum_text,
    enum_format,
    enum_same,
    enum_property,
    enum_property_before,
    enum_repr,
    getter,
    getter_before,
    setter,
    made,
    class_made,
    lambda_later,
    handler,
    final,
    with_,
    else_,
    elif_,
    argument,
    augmented,
    comprehension,
    kept,
    kept_text,
]:
    try:
        print(f(1))
    except AttributeError as e:
        print(e)
