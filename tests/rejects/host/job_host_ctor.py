# error: 7:9: area, which runs as a job (jobs.submit at line 12), makes an object of the host class Point
from shapes import Point
from snakehead import jobs


def area(x: float) -> float:
    p = Point(x, x)
    return p.x * p.y


def main() -> None:
    j = jobs.submit(area, 2.0)
    print(j.result())
