"""The program's driver under CPython (tasks_run.cpp is the compiled one): setup(), then one
frame at a time the scheduler's tasks stage, with garbage made between frames; CPython's own
collector runs as it likes. The engine, whose exceptions the tasks use, is engine/'s stand-in."""
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent / "engine"))

from mockcore import install, run_frame  # type: ignore[attr-defined]  # noqa: E402  # the driver's side: not in the stub
from tasks import churn, setup  # noqa: E402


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
