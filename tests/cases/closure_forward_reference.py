from typing import Callable


def outer() -> int:
    def g() -> int:
        return x

    x = 5
    return g()


def outer2() -> int:
    base = 0
    for i in range(3):
        base += i
    fs: list[Callable[[], int]] = []
    fs.append(lambda: base + y)
    y = 10
    return fs[0]()


def outer4() -> int:
    def a() -> int:
        return b()

    def b() -> int:
        return w

    w = 7
    return a()


def outer5() -> int:
    fs: list[Callable[[], int]] = []
    base = 1
    for k in range(3):
        fs.append(lambda: k + m + base)
    m = 100
    return fs[0]() + fs[2]()


def annotated() -> str:
    def greet() -> str:
        return prefix + name

    prefix: str = "hello, "
    name = "world"
    return greet()


def mutual(n: int) -> bool:
    def is_even(k: int) -> bool:
        return k == 0 or is_odd(k - 1)

    def is_odd(k: int) -> bool:
        return k != 0 and is_even(k - 1)

    return is_even(n)


def nested_levels() -> int:
    def outer_fn() -> int:
        def inner_fn() -> int:
            return limit * 2

        return inner_fn() + 1

    limit = 20
    return outer_fn()


def rebound() -> int:
    def get() -> int:
        return v

    v = 1
    first = get()
    v = 2
    return first * 10 + get()


def two_closures() -> str:
    def g() -> int:
        return x

    def h() -> int:
        return x

    try:
        r = h()
    except NameError as e:
        before = str(e)
    else:
        before = str(r)
    x = 5
    return before + " / " + str(g() + h())


def called_in_loop() -> str:
    fs: list[Callable[[], int]] = []
    out = ""
    for k in range(2):
        fs.append(lambda: k + m)
        try:
            out += str(fs[k]()) + ","
        except NameError as e:
            out += type(e).__name__ + ","
    m = 100
    return out + str(fs[0]())


class Holder:
    def __init__(self) -> None:
        self.cb: Callable[[], int] = lambda: 0


saved: list[Callable[[], int]] = []


def via_global() -> str:
    def early() -> int:
        return late

    saved.append(early)
    msg = ""
    try:
        saved[0]()
    except NameError as e:
        msg = str(e)
    late = 7
    return msg + " / " + str(saved[0]())


def via_attribute() -> str:
    obj = Holder()
    obj.cb = lambda: val
    msg = ""
    try:
        obj.cb()
    except NameError as e:
        msg = str(e)
    val = 3
    return msg + " / " + str(obj.cb())


def uncaught_message() -> int:
    def get() -> int:
        return nothing_yet

    out = 0
    try:
        out = get()
    except Exception as e:
        out = len(str(e))
    nothing_yet = 1
    return out + get()


class Node:
    def __init__(self, value: int) -> None:
        self.value = value


def narrowed() -> str:
    def peek() -> int:
        if node is not None:
            return node.value
        return -1

    out = ""
    try:
        out = str(peek())
    except NameError as e:
        out = type(e).__name__
    node: Node | None = Node(8)
    return out + " " + str(peek())


print(narrowed())
print(two_closures())
print(called_in_loop())
print(via_global())
print(via_attribute())
print(uncaught_message())
print(annotated(), mutual(10), mutual(7), nested_levels(), rebound())
print(outer(), outer2(), outer4(), outer5())
