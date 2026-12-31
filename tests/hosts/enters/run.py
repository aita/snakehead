"""The program's driver under CPython (enters_run.cpp is the compiled one)."""

from enters import finish, frame, setup


def main() -> None:
    w = setup()
    for k in range(1, 401):
        frame(w, k)
    while w.rounds == 0:
        pass
    print(finish(w))


if __name__ == "__main__":
    main()
