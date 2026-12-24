"""The log's sink, set by the main thread, runs on the thread that logs: what it names is any thread's."""

from threading import Thread

from snakehead import log

seen: list[str] = []
main_only: list[int] = []


def sink(r: log.Record) -> None:
    seen.append(r.msg)


def work() -> None:
    log.warning("from a thread")


def main() -> None:
    log.configure(sink=sink)
    for _ in range(3):
        t = Thread(target=work)
        t.start()
        t.join()
    main_only.append(1)
    print(seen, main_only)


main()
