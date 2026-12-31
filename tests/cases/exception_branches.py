# What fails where its own function catches it, in a clause that cannot tell, is a jump and no exception (docs/design/exceptions.md,
# "A branch in the place of the raise"); the clauses that can tell see what CPython shows them
import sys
import traceback
from collections.abc import Iterator


class Own(Exception):
    pass


class Below(Own):
    pass


class Made(Exception):
    def __init__(self, n: int) -> None:
        super().__init__(n)
        print("made", n)


class Key:
    def __init__(self, n: int) -> None:
        self.n = n

    def __hash__(self) -> int:
        if self.n == 3:
            raise KeyError("in the hash")
        return self.n

    def __eq__(self, other: object) -> bool:
        return isinstance(other, Key) and other.n == self.n


def handled() -> str:
    e = sys.exception()
    return "nothing" if e is None else f"{type(e).__name__} {e} {e.__context__!r}"


def key(d: dict[int, int], k: int) -> int:
    t = 0
    for i in range(4):
        try:
            t += d[k + i] * 10
            t += d[i]
        except KeyError:
            t -= 1
        else:
            t += 1000
    return t


def names(d: dict[str, str], k: str) -> str:
    try:
        return d[k]
    except KeyError:
        return "no " + k


def pairs(d: dict[tuple[int, str], float], a: int, b: str) -> float:
    try:
        return d[a, b]
    except LookupError:
        return -1.0


def count(words: list[str]) -> dict[str, int]:
    out: dict[str, int] = {}
    for w in words:
        try:
            out[w] += 1
        except KeyError:
            out[w] = 1
    return out


def nested(d: dict[int, dict[str, int]], k: int, s: str) -> int:
    try:
        d[k][s] *= 3
    except KeyError:
        return -1
    return d[k][s]


def item(xs: list[int], i: int) -> int:
    try:
        return xs[i]
    except IndexError:
        return -100


def store(xs: list[int], i: int) -> int:
    try:
        xs[i] += 5
        xs[i + 1] = 7
    except IndexError:
        return -1
    return sum(xs)


def letters(s: str, i: int) -> str:
    try:
        return s[i] + s[i + 1]
    except IndexError:
        return "none"


def octets(b: bytes, i: int) -> int:
    try:
        return b[i] - b[i - 1]
    except IndexError:
        return -1


def many(t: tuple[int, ...], i: int) -> int:
    try:
        return t[i]
    except (KeyError, IndexError):
        return -1


def far(xs: list[int], i: int) -> str:
    try:
        xs[i << 70]
        return "there"
    except IndexError:
        return "far"


def share(a: int, b: int) -> int:
    try:
        return a // b + a % b
    except ZeroDivisionError:
        return -1


def part(a: float, b: float) -> float:
    try:
        return a / b
    except ArithmeticError:
        return -1.0


def raised(n: int) -> int:
    t = 0
    for i in range(n):
        try:
            if i % 5 == 0:
                raise ValueError("five")
            if i % 5 == 1:
                raise Below
            if i % 5 == 2:
                raise Own(i, "two")
            for j in range(9):
                if j == i:
                    raise KeyError(j)
            t += 100
        except ValueError:
            t += 1
        except Below:
            t += 2
            continue
        except Own:
            t += 4
        except LookupError:
            t += 8
            if t > 90:
                break
        t += 1000
    return t


def order(d: dict[int, int], k: int) -> int:
    try:
        return say(1) + d[k] + say(2)
    except KeyError:
        return -1


def say(n: int) -> int:
    print("say", n)
    return n


def constructed(i: int) -> str:
    try:
        if i == 0:
            raise Made(say(i))
        raise ValueError(say(i))
    except Made:
        return "made"
    except ValueError:
        return "value"


def digits(n: int) -> str:
    try:
        raise KeyError(f"{n}")
    except KeyError:
        return "key"
    except ValueError:
        return "too long"


def of_errno() -> str:
    try:
        raise OSError(2, "none")
    except FileNotFoundError:
        return "file"
    except OSError:
        return "os"


def first_clause(d: dict[int, int], xs: list[int]) -> str:
    try:
        return str(d[9] + xs[9])
    except LookupError:
        return "lookup"
    except KeyError:
        return "key"


def keyed(d: dict[Key, int], n: int) -> int:
    try:
        return d[Key(n)]
    except KeyError:
        return -n


# what the clause, or what it calls, sees
def seen(d: dict[int, int]) -> None:
    try:
        d[5]
    except KeyError:
        print("seen", handled())
    try:
        raise Own("own")
    except Own:
        try:
            d[6]
        except KeyError:
            print("inner", handled())
        try:
            d[7]
        except KeyError:
            pass
        print("outer", handled())
    print(handled())


def context(d: dict[int, int]) -> None:
    try:
        try:
            d[8]
        except KeyError:
            raise Own("from the clause")
    except Own as e:
        print(repr(e), repr(e.__context__), e.__suppress_context__)
    try:
        try:
            d[8]
        except KeyError:
            [1][len(d)]
    except IndexError as e:
        print(repr(e), repr(e.__context__))
    try:
        try:
            raise Own("again")
        except Own:
            raise
    except Own as e:
        print(repr(e), [f.name for f in traceback.extract_tb(e.__traceback__)])


# an exception that the program holds: the raise is seen in it, whatever the clause does
def held(d: dict[int, int]) -> None:
    kept = Own("kept")
    for _ in range(2):
        try:
            raise kept
        except Own:
            pass
    print([f.name for f in traceback.extract_tb(kept.__traceback__)], repr(kept.__context__))
    other = ValueError("other")
    try:
        d[9]
    except KeyError:
        try:
            throws(other)
        except ValueError:
            pass
    print([f.name for f in traceback.extract_tb(other.__traceback__)], repr(other.__context__))


def throws(e: ValueError) -> None:
    raise e


def last(d: dict[int, int], k: int) -> int:
    t = 0
    try:
        t += d[k]
    except KeyError:
        t -= 1
        return t
    finally:
        t += 10
        print("finally", t, handled())
    return t


def inner_finally(d: dict[int, int], k: int) -> int:
    t = 0
    try:
        try:
            t += d[k]
        finally:
            print("on the way", handled())
            t += 10
    except KeyError:
        t += 100
    return t


class Manager:
    def __enter__(self) -> None:
        print("enter")

    def __exit__(self, kind: object, value: BaseException | None, tb: object) -> None:
        print("exit", repr(value))


def managed(d: dict[int, int], k: int) -> int:
    try:
        with Manager():
            return d[k]
    except KeyError:
        return -1


def steps(n: int) -> Iterator[int]:
    try:
        for i in range(n):
            yield i
    finally:
        print("closed")


def looped(d: dict[int, int]) -> int:
    t = 0
    try:
        for i in steps(5):
            t += d[i]
    except KeyError:
        t += 100
    return t


def gives(d: dict[int, int]) -> Iterator[int]:
    for i in range(6):
        try:
            v = d[i]
        except KeyError:
            v = -1
        yield v
        try:
            yield d[i + 1]
        except KeyError:
            yield -2


def comprehended(d: dict[int, int], ks: list[int]) -> int:
    try:
        return sum([d[k] for k in ks])
    except KeyError:
        return -1


def either(d: dict[int, int], k: int) -> int:
    try:
        return 1 if k == 0 or d[k] > 2 and d[k + 1] > 0 else 2
    except KeyError:
        return 3


def closure(d: dict[int, int], k: int) -> int:
    t = 0

    def add() -> None:
        nonlocal t
        try:
            t += d[k]
        except KeyError:
            t -= 1

    add()
    add()
    return t


def below(d: dict[int, int], k: int) -> int:
    try:
        return key(d, k) + d[k] + deep(d, k)
    except KeyError:
        return -7


def deep(d: dict[int, int], k: int) -> int:
    return d[k + 1]


def tail(d: dict[int, int], k: int) -> None:
    try:
        print("got", d[k])
        return
    except KeyError:
        pass
    print("missing", k)


def main() -> None:
    d = {1: 2, 2: 3, 3: 4}
    for k in range(-1, 6):
        print(k, key(d, k), order(d, k), below(d, k), either(d, k), closure(d, k), last(d, k), inner_finally(d, k), managed(d, k))
        tail(d, k)
    print(names({"a": "b"}, "a"), names({"a": "b"}, "é"), pairs({(1, "x"): 2.5}, 1, "x"), pairs({(1, "x"): 2.5}, 1, "y"))
    print(count("a b a c b a".split()), nested({1: {"a": 2}}, 1, "a"), nested({1: {"a": 2}}, 1, "b"), nested({1: {"a": 2}}, 2, "a"))
    for i in range(-5, 5):
        print(i, item([1, 2, 3], i), store([1, 2, 3], i), letters("héé", i), octets(b"abc", i), many((4, 5, 6), i), far([1], i), share(7, i), part(1.0, i))
    print(raised(4), raised(20), [constructed(i) for i in range(2)], digits(12), digits(10**5000), of_errno())
    print(first_clause(d, []), keyed({Key(1): 5}, 1), keyed({Key(1): 5}, 2), keyed({Key(1): 5}, 3))
    seen(d)
    context(d)
    held(d)
    print(looped(d), list(gives(d)), comprehended(d, [1, 2]), comprehended(d, [1, 9]))


for _ in range(3):
    main()
