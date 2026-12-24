# error: 8:16: f is claimed @noraise (line 6), but this makes the text of a list[int], which may hold an int of any size
from snakehead.pragma import noraise
from dataclasses import dataclass


@noraise
def f(n: list[int]) -> None:
    print("x", n)


f([1])
