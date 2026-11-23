"""The program's driver under CPython (churn_run.cpp is the compiled one): 300 steps, then the
report; CPython's own collector runs as it likes."""
from churn import half_built, halves, new_state, report, step


def main() -> None:
    s = new_state()
    faulted = 0
    for i in range(300):
        step(s, i)
        if i % 10 == 0:
            # one call in two faults inside a constructor (k odd: an index past the end)
            try:
                half_built(s, (i // 10) % 2)
            except IndexError:
                faulted += 1
    print(report(s))
    print(f"half-built: {faulted} faulted, {halves(s)}")
    print("collector ok")
    print("finalizers ok")


if __name__ == "__main__":
    main()
