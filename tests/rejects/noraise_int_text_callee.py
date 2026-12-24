# error: 7:16: f is claimed @noraise (line 14), and calls h, which calls g, but this makes the text of an int of any size
from snakehead.pragma import noraise
from dataclasses import dataclass


def g(n: int) -> str:
    return f"a{n}"


def h(n: int) -> str:
    return g(n)


@noraise
def f(n: int) -> None:
    h(n)


f(1)
