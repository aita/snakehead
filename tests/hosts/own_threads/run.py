"""The program's driver under CPython (own_threads_run.cpp is the compiled one)."""

from threading import Thread

from own_threads import report, setup, work


def main() -> None:
    b = setup()

    def frames(who: int) -> None:
        for frame in range(100):
            work(b, who, frame)

    for _ in range(2):
        others = [Thread(target=frames, args=(who,)) for who in (1, 2, 3)]
        for t in others:
            t.start()
        frames(0)
        for t in others:
            t.join()
    print(report(b))


if __name__ == "__main__":
    main()
