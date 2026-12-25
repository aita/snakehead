"""The program's driver under CPython (shared_frames_run.cpp is the compiled one)."""

from shared_frames import frame, report, setup


def main() -> None:
    for step in ("collect_step", "collect_within"):
        w = setup()
        for _ in range(2500):
            frame(w)
        print(report(w))
        print(step, "bounded")


if __name__ == "__main__":
    main()
