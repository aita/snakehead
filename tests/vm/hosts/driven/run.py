"""The driver under CPython (driven_run.cpp is the compiled one)."""
from driven import fail, greet, report, scale, step


def main() -> None:
    total = 0
    for i in range(5):
        total = step(i * 10)
    print("total", total)
    print("scaled", scale(1.5, 4))
    print(greet("vm", False), greet("vm", True))
    report()
    try:
        fail(5)
    except IndexError:
        print("fail faulted")
    print("after", fail(1))


if __name__ == "__main__":
    main()
