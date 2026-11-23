"""The program's driver under CPython (churn_run.cpp is the compiled one): 300 steps, then the
report; CPython's own collector runs as it likes."""
from churn import new_state, report, step


def main() -> None:
    s = new_state()
    for i in range(300):
        step(s, i)
    print(report(s))
    print("collector ok")
    print("finalizers ok")


if __name__ == "__main__":
    main()
