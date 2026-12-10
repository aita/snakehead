# error: 9:9: area, which runs as a job (submit() at line 14), makes an object of the host class Point
from shapes import Point
from concurrent.futures import InterpreterPoolExecutor

pool = InterpreterPoolExecutor()


def area(x: float) -> float:
    p = Point(x, x)
    return p.x * p.y


def main() -> None:
    j = pool.submit(area, 2.0)
    print(j.result())
