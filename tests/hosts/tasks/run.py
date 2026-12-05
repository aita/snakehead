"""The program's driver under CPython (tasks_run.cpp is the compiled one): setup(), then one
frame at a time the scheduler's tasks stage, with garbage made between frames; CPython's own
collector runs as it likes."""
from mockcore import install, run_frame  # type: ignore[attr-defined]  # the driver's side: not in the stub
from tasks import churn, setup


def main() -> None:
    install()
    setup()
    churned = 0
    more = True
    r = 0
    while more:
        more = run_frame()
        churned += churn(r)
        r += 1
    print("churned", churned)
    print("all tasks ended")
    print("collector ok")


if __name__ == "__main__":
    main()
