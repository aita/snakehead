"""Functions a host's driver calls (driven_run.cpp; run.py under CPython): with ints, a float, a
str, a bool and none; an exception that leaves one, which the driver sees as a fault."""


def step(n: int) -> int:
    return sum([n, n * 2, 1])


def scale(x: float, by: int) -> float:
    return x * by


def greet(name: str, loud: bool) -> str:
    text = "hello " + name
    return text.upper() if loud else text


def report() -> None:
    print("report", [step(i) for i in range(3)])


def fail(n: int) -> int:
    return [1, 2][n]
