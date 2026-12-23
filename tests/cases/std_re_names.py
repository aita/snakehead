# re.findall() and re.split() take the type of a pattern's groups only from a name that is bound once:
# a parameter and a comprehension's variable are bindings too; and what is no
# group in a pattern: a comment.
import re
from typing import Any


def shown(xs: list[Any]) -> str:
    # each result: a str as it is, a tuple as its length
    return " ".join(x if isinstance(x, str) else "None" if x is None else "tuple" for x in xs)


Q = "a"


def param(s: str, P: str) -> None:
    if P == "":
        P = "a"
    print(shown(re.findall(P, s)), len(re.split(P, s)))


def default(s: str, P: str = "") -> None:
    if P == "":
        P = "a"
    print(shown(re.findall(P, s)))


def pattern(s: str, p: re.Pattern[str], again: bool) -> None:
    if again:
        p = re.compile("a")
    print(shown(p.findall(s)), len(p.split(s)))


def comp(s: str) -> None:
    P = "a"
    print(shown(re.findall(P, s)))
    print([len(re.findall(P, s)) for P in ["a", "(a)(b)"]])
    print([len(re.findall(Q, s)) for Q in ["a", "(a)(b)"]])
    print({P: len(re.split(P, s)) for P in ["a", "(a)(b)"]}, shown(re.findall(P, s)))


def inner(s: str) -> None:
    P = "a"

    def f(P: str) -> None:
        print(shown(re.findall(P, s)))

    def g(Q: str) -> None:
        print(shown(re.findall(Q, s)))

    f("(a)(b)")
    g("(a)(b)")
    print(shown(re.findall(P, s)))


def loop(s: str) -> None:
    for Q in ["a", "(a)(b)"]:
        print(shown(re.findall(Q, s)))


def star(s: str, *P: str) -> None:
    for x in P:
        print(shown(re.findall(x, s)))


param("abab", "(a)(b)")
param("abab", "")
default("abab", "(a)(b)")
pattern("abab", re.compile("(a)(b)"), False)
comp("abab")
inner("abab")
loop("abab")
star("abab", "a", "(a)(b)")
print(re.findall(Q, "aba"))
print(re.findall(r"(?#[)(a)(b)", "ab"), re.findall(r"(?#(()a", "ab"), re.split(r"(?#()a", "bab"))
# a group that is empty, past the end
p = re.compile(r"()\1")
m = p.search("abcdefgh", 6, 3)
print(m.span() if m is not None else None)
q = re.compile(r"(x?)\1y")
print(q.search("xxy", 1, 0), re.search(r"(a)\1", "aab"), re.search(r"(a)\1", "ab"))
re.compile("a|(b)", re.DEBUG)
print(re.DEBUG.value)
