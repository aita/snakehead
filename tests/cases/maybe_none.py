"""`T | Any`: a value that may be None but seldom is, as typeshed types it (Match.group()): used as
a T where a T is needed, where None raises what CPython does."""

from collections.abc import Iterator
from typing import Any


class Node:
    def __init__(self, name: str) -> None:
        self.name = name

    def shout(self) -> str:
        return self.name.upper()


class Holder:
    def __init__(self, value: str | Any) -> None:
        self.value = value

    def show(self) -> str:
        return "none" if self.value is None else self.value.upper()


def text(x: int) -> str | Any:
    return None if x < 0 else "text" + str(x)


def number(x: int) -> int | Any:
    return None if x < 0 else x


def node(x: int) -> Node | Any:
    return None if x < 0 else Node("n" + str(x))


def words(x: int) -> list[str] | Any:
    return None if x < 0 else ["a", "b"] * x


def length(s: str) -> int:
    return len(s)


def pick(x: int) -> str:
    return text(x)


def names(k: int) -> Iterator[str | Any]:
    for i in range(k):
        yield text(i - 1)


def same[T](x: T) -> T:
    return x


def twice[S: (str, bytes)](a: S, b: S) -> S:
    return a + b


def shown[N: Node](n: N) -> str:
    return n.shout()


def generic(x: int) -> None:
    print(same(text(x)), same(text(1)).upper(), same([text(x)]))
    try:
        print(twice(text(x), "-"), twice("-", text(x)), shown(node(x)))
    except TypeError:
        print("TypeError")
    except AttributeError:
        print("AttributeError")


def uses(x: int) -> None:
    t = text(x)
    n = number(x)
    print(t, n, node(x) is None, t is None, n is not None)
    print(f"[{t}] {t!r} {n}", str(t), repr(t))
    print(t == "text1", "text1" == t, t != "text1", t == None)  # noqa: E711
    if t is not None:
        print("some", t, t.upper(), len(t))
    if t:
        print("true", t, t + "!")
    if not t:
        print("false", t)
    print("yes" if t else "no", t in ("text1", "b"), t in ["text1"], t not in {"text1": 1})
    print([t, "x"], ["x", t], {"k": "v", "t": t}, (t, n))
    h = Holder(t)
    print(h.show(), h.value)
    if h.value is not None:
        print(h.value.lower())
    h.value = "set"
    print(h.value.upper())
    w = t if x > 0 else "less"
    print(w)


def errors(x: int) -> None:
    t = text(x)
    n = number(x)
    for k in range(35):
        try:
            if k == 0:
                print(t.upper())
            elif k == 1:
                print(t + "x")
            elif k == 2:
                print("x" + t)
            elif k == 3:
                print(n + 1)
            elif k == 4:
                print(1 - n)
            elif k == 5:
                print(n * 2.5)
            elif k == 6:
                print(-n)
            elif k == 7:
                print(t[0])
            elif k == 8:
                print(t[1:])
            elif k == 9:
                print(len(t))
            elif k == 10:
                print(int(t[4:]) if t is not None else int(text(-1)))
            elif k == 11:
                print(float(n))
            elif k == 12:
                print(n < 5)
            elif k == 13:
                print("t" >= t)
            elif k == 14:
                for c in t:
                    print(c, end=" ")
                print()
            elif k == 15:
                print(node(x).name)
            elif k == 16:
                print(node(x).shout())
            elif k == 17:
                node(x).name = "z"
                print("stored")
            elif k == 18:
                print(words(x)[0])
            elif k == 19:
                print(sorted(words(x), reverse=True))
            elif k == 20:
                print("t" in t)
            elif k == 21:
                print(t in "a text1 b")
            elif k == 22:
                print(abs(n), chr(97 + n))
            elif k == 23:
                print(ord(t[0]))
            elif k == 24:
                print(t * 2)
            elif k == 25:
                print("ab" * n)
            elif k == 26:
                print(hex(n))
            elif k == 27:
                print(round(n))
            elif k == 28:
                print("%s %s" % (t, n))
            elif k == 29:
                print([1, 2, 3][n])
            elif k == 30:
                print(sum(range(n)))
            elif k == 31:
                print(1 << n, n & 1, n // 1)
            elif k == 32:
                print(max(n, 3))
            elif k == 33:
                print("-".join(words(x)))
            elif k == 34:
                print({"text1": 5}[t])
        except (TypeError, AttributeError, KeyError) as e:
            print(k, type(e).__name__, e)


def passed(x: int) -> None:
    """Snakehead's own text: CPython finds the None later, or never."""
    try:
        print(length(text(x)))
    except TypeError:
        print("TypeError")
    try:
        s: str = text(x)
        print(s.upper())
    except (TypeError, AttributeError):
        print("raised")
    try:
        print(pick(x).upper())
    except (TypeError, AttributeError):
        print("raised")


def main() -> None:
    uses(1)
    uses(-1)
    errors(1)
    errors(-1)
    generic(1)
    passed(1)
    generic(-1)
    passed(-1)
    xs = [text(i) for i in range(-1, 2)]
    print(xs, [x for x in xs if x is not None])
    print(list(names(3)))
    d: dict[str, str | Any] = {"a": text(1), "b": None}
    for k, v in d.items():
        print(k, v)
    print(d["a"].upper(), d.get("b"))
    ys: list[str | None] = [text(0), text(-1)]
    print(ys)


if __name__ == "__main__":
    main()
