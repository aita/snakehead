# expect: RuntimeError: threads can only be started once
# expect-line: 44
"""Several threads call one Thread's start(): one has it, the others an error. (CPython's own test and
its set are apart: two may pass.)"""

from threading import Lock, Thread

ran: list[int] = []


def work() -> None:
    ran.append(1)


def starts(t: Thread, lock: Lock, out: list[str]) -> None:
    try:
        t.start()
        said = "started"
    except RuntimeError as e:
        said = str(e)
    with lock:
        out.append(said)


def main() -> None:
    lock = Lock()
    t = Thread(target=work)
    for k in range(100):
        out: list[str] = []
        t = Thread(target=work)
        ts = [Thread(target=starts, args=(t, lock, out)) for _ in range(4)]
        for u in ts:
            u.start()
        for u in ts:
            u.join()
        t.join()
        if (
            out.count("started") != 1
            or out.count("threads can only be started once") != 3
        ):
            raise ValueError(f"{out}")
        if len(ran) != k + 1:
            raise ValueError(f"{len(ran)}")
    t.start()


if __name__ == "__main__":
    main()
