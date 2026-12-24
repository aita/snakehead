"""Chains of str additions made one str (docs/design/hir-opt.md, concat): the same text, order of
effects and exceptions as with a str for each step."""

from collections.abc import Iterator
from dataclasses import dataclass

LOG: list[str] = []


def said(x: str) -> str:
    LOG.append(x)
    if x == "stop":
        raise ValueError("stopped at " + x + " after " + str(len(LOG)))
    return x


@dataclass
class Name:
    first: str
    last: str

    def __str__(self) -> str:
        LOG.append("str of " + self.first)
        return self.last + ", " + self.first

    def tag(self, n: int) -> str:
        return "<" + self.first + " " + self.last + " n=" + str(n) + ">"


def texts(a: str, b: str, n: int, x: float, yes: bool) -> None:
    print("(" + a + ", " + b + ")", a + b + a, "" + a + "", ("x" + "y") + a + ("z" + b))
    print("n=" + str(n) + ";x=" + str(x) + ";" + str(yes) + "." + str(a), f"<{a + b}|{a + ':' + b + '!'}>", f"{f'{n}'}{f'{x:.3f}' + b}")
    print(len(a + "é" + b), (a + "日本" + b)[-1:], (a + "\0" + b).count("\0"), a + "" + "" == a, repr(a + "\ud800" + b))
    print(str(n) + str(n), "%d" % n + "/" + "%s" % a, str(n > 0) + "é" + str(-n))


def order(n: Name) -> None:
    print(said("a") + said("b") + said("c"), LOG)
    LOG.clear()
    print("[" + f"{n}" + "]" + said("after") + str(n), LOG)
    LOG.clear()
    print(f"{n}{said('p') + '-' + said('q')}{n}", LOG)
    LOG.clear()
    try:
        print("x" + said("one") + said("stop") + said("never"))
    except ValueError as e:
        print(e, LOG)
    LOG.clear()


def changed() -> str:
    a = "a"

    def turn() -> str:
        nonlocal a
        a = a + "b" + a
        return "|"

    return a + turn() + a + turn() + a


def grown(words: list[str]) -> str:
    """Locals that grow in place, beside chains that read them."""
    s = ""
    t = "t"
    kept: list[str] = []
    for w in words:
        s += w + ", " + str(len(s)) + ";"
        t = t + w + "."
        kept.append("<" + s + ">")
        u = s + t + s
        s = "^" + s + "$" + w if len(w) == 3 else s
        kept.append(u)
    return "\n".join(kept) + "\n" + s + "\n" + t


def long(a: str) -> str:
    return (
        f"{a}0" + f"{a}1" + f"{a}2" + f"{a}3" + f"{a}4" + f"{a}5" + f"{a}6" + f"{a}7" + f"{a}8" + f"{a}9"
        + f"{a}0" + f"{a}1" + f"{a}2" + f"{a}3" + f"{a}4" + f"{a}5" + f"{a}6" + f"{a}7" + f"{a}8" + f"{a}9"
        + f"{a}0" + f"{a}1" + f"{a}2" + f"{a}3" + f"{a}4" + f"{a}5" + f"{a}6" + f"{a}7" + f"{a}8" + f"{a}9"
        + f"{a}0" + f"{a}1" + f"{a}2" + f"{a}3" + f"{a}4" + f"{a}5" + f"{a}6" + f"{a}7" + f"{a}8" + f"{a}9"
        + f"{a}0" + f"{a}1" + f"{a}2" + f"{a}3" + f"{a}4" + f"{a}5" + f"{a}6" + f"{a}7" + f"{a}8" + f"{a}9"
        + f"{a}0" + f"{a}1" + f"{a}2" + f"{a}3" + f"{a}4" + f"{a}5" + f"{a}6" + f"{a}7" + f"{a}8" + f"{a}9"
        + f"{a}0" + f"{a}1" + f"{a}2" + f"{a}3" + f"{a}4" + f"{a}5" + f"{a}6" + f"{a}7" + f"{a}8" + f"{a}9"
        + f"{a}0" + f"{a}1" + f"{a}2" + f"{a}3" + f"{a}4" + f"{a}5" + f"{a}6" + f"{a}7" + f"{a}8" + f"{a}9"
        + f"{a}0" + f"{a}1" + f"{a}2" + f"{a}3" + f"{a}4" + f"{a}5" + f"{a}6" + f"{a}7" + f"{a}8" + f"{a}9"
        + f"{a}0" + f"{a}1" + f"{a}2" + f"{a}3" + f"{a}4" + f"{a}5" + f"{a}6" + f"{a}7" + f"{a}8" + f"{a}9"
        + f"{a}0" + f"{a}1" + f"{a}2" + f"{a}3" + f"{a}4" + f"{a}5" + f"{a}6" + f"{a}7" + f"{a}8" + f"{a}9"
        + f"{a}0" + f"{a}1" + f"{a}2" + f"{a}3" + f"{a}4" + f"{a}5" + f"{a}6" + f"{a}7" + f"{a}8" + f"{a}9"
        + f"{a}0" + f"{a}1" + f"{a}2" + f"{a}3" + f"{a}4" + f"{a}5" + f"{a}6" + f"{a}7" + f"{a}8" + f"{a}9"
        + f"{a}0" + f"{a}1" + f"{a}2" + f"{a}3" + f"{a}4" + f"{a}5" + f"{a}6" + f"{a}7" + f"{a}8" + f"{a}9"
        + f"{a}0" + f"{a}1" + f"{a}2" + f"{a}3" + f"{a}4" + f"{a}5" + f"{a}6" + f"{a}7" + f"{a}8" + f"{a}9"
    )


def lines(n: int) -> Iterator[str]:
    for k in range(n):
        got = str(k) + ": " + "*" * k + "!"
        yield got + "/" + got + str(k * 10**30)


def total[T: (int, str)](xs: list[T]) -> str:
    out = "of "
    for x in xs:
        out = out + str(x) + " "
    return "(" + out + ")" + str(len(xs))


def past(k: int, n: int) -> str:
    """An int's text past 4300 digits is an error where it stands: what is after it does not run."""
    LOG.clear()
    try:
        if k == 0:
            return said("a") + str(n) + said("b")
        if k == 1:
            return "<" + f"{n}" + said("b") + ">"
        if k == 2:
            return str(1) + said("a") + str(n) + said("stop")
        if k == 3:
            return said("a") + said("stop") + str(n)
        if k == 4:
            return "=" + str(n) + (said("b") + str(n))
        return "last " + str(n) + "."
    except ValueError as e:
        return str(e)[:30]


def named(n: int) -> str:
    """Assignment expressions among the pieces."""
    s = "s"
    text = s + str(n) + (s := "t") + s + str(n := n + 1) + str(n) + "."
    return text + s + str(n)


HEAD = "== " + str(6 * 7) + " " + "head" + " =="


def main() -> None:
    print(HEAD)
    texts("left", "ß", 12, 0.1, True)
    texts("", "", -3, -0.0, False)
    texts("€", "r" * 70, 10**40, 1e300, True)
    order(Name("Ada", "Lovelace"))
    print(Name("Alan", "Turing").tag(3), changed())
    print(grown(["one", "two", "three", "four", "six"]))
    print(list(lines(4)), total([1, 2]), total(["a"]))
    print(long("x"), long(""))
    for k in range(6):
        print(k, past(k, 7), LOG, past(k, 10**5000), LOG)
    print(named(8))
    LOG.clear()
    print("last" + said("x") + said("stop") + "!")


if __name__ == "__main__":
    main()
