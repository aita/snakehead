"""The program's driver under CPython (reflect_gc_run.cpp is the compiled one): 600 steps, then
the report; CPython's own collector runs as it likes."""
from reflect_gc import new_state, report, step


def main() -> None:
    s = new_state()
    for i in range(600):
        step(s, i)
    print(report(s))
    print("collector ok")


if __name__ == "__main__":
    main()
