# SPDX-License-Identifier: MIT
"""snakehead.log with threads: whole lines, one sink for the process, a stack of its own for each thread."""
import threading

from snakehead import log


class Lines:
    def __init__(self) -> None:
        self.lines: list[str] = []

    def write(self, s: str, /) -> int:
        self.lines.append(s)
        return len(s)


def work(k: int, n: int) -> None:
    mine = log.bind(worker=k)
    for i in range(n):
        mine.info("step", i=i, xs=[k, i])


def apart(k: int, out: list[int]) -> None:
    # (a new thread starts with none of its starter's `with log.to(...)`)
    log.info("to the process", k=k)
    with log.capture() as cap:
        for i in range(50):
            log.info("kept", i=i)
    out.append(len(cap.records) if all([r.thread == threading.get_ident() for r in cap.records]) else -1)


def changes(done: threading.Event) -> None:
    n = 0
    while not done.is_set():
        log.configure(level=log.INFO if n % 2 == 0 else log.DEBUG, values={"n": 0})
        n += 1


def main() -> None:
    lines = Lines()
    kept: list[log.Record] = []
    log.configure(sink=log.tee((0, log.Json(lines)), (0, kept.append)))
    threads = [threading.Thread(target=work, args=(k, 200)) for k in range(4)]
    for t in threads:
        t.start()
    for t in threads:
        t.join()
    print(len(lines.lines), len(kept), all([s.startswith('{"time":') and s.endswith("}\n") and s.count("\n") == 1 for s in lines.lines]))
    for k in range(4):
        # each thread's records in their order
        order = [s for s in lines.lines if f'"worker":{k},' in s]
        print(k, len(order), all([f'"i":{i},"xs":[{k},{i}]' in s for i, s in enumerate(order)]), all(['"thread":' in s for s in order]))
    print(len({r.thread for r in kept}), threading.get_ident() in {r.thread for r in kept})

    text = Lines()
    log.configure(sink=log.Text(text, time=False))
    counts: list[int] = []
    with log.capture() as cap:
        more = [threading.Thread(target=apart, args=(k, counts)) for k in range(3)]
        for t in more:
            t.start()
        for t in more:
            t.join()
        log.info("the main thread's")
    print(cap.messages(), counts, sorted(text.lines))

    done = threading.Event()
    log.configure(sink=log.Text(Lines(), time=False))
    turning = threading.Thread(target=changes, args=(done,))
    turning.start()
    work(9, 300)
    done.set()
    turning.join()
    print("done")


if __name__ == "__main__":
    main()
