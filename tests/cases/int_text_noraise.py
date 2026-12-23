from dataclasses import dataclass

from snakehead import i64, noraise


@dataclass
class D:
    n: i64
    s: str


@noraise
def fixed(n: i64, b: bool, x: float) -> str:
    return f"{n} {b} {x}" + str(5)


@noraise
def ranged(n: int) -> str:
    if -(2**63) <= n < 2**63:
        return str(n)
    return "big"


@noraise
def caught(n: int) -> str:
    try:
        return f"<{n}>"
    except ValueError:
        return "too long"


@noraise
def counted(k: i64) -> int:
    t = 0
    for i in range(10):
        print(i, end=" ")
        t += len(str(i))
    print(D(k, "a"), [k])
    return t


print(fixed(i64(3), True, 1.5), ranged(7), ranged(10**5000), caught(10**5000), caught(4), counted(i64(2)))
