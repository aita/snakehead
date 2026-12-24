# logging from several threads: one logger of a name, and a record is one write.
import logging
from threading import Lock, Thread


class Out:
    def __init__(self) -> None:
        self.parts: list[str] = []
        self.lock = Lock()

    def write(self, s: str) -> int:
        with self.lock:
            self.parts.append(s)
        return len(s)


out = Out()
logging.basicConfig(stream=out, format="%(name)s %(message)s", level=logging.INFO)


def work(k: int) -> None:
    for i in range(300):
        log = logging.getLogger(f"w.{i % 7}.{(i + k) % 3}")
        log.info("%d:%d", k, i)


def main() -> None:
    threads = [Thread(target=lambda: work(1)), Thread(target=lambda: work(2)), Thread(target=lambda: work(3)),
               Thread(target=lambda: work(4))]
    for t in threads:
        t.start()
    for t in threads:
        t.join()
    print(len(out.parts), all([p.endswith("\n") and p.count("\n") == 1 and p.startswith("w.") for p in out.parts]))
    print(sorted(out.parts)[:3])
    print(logging.getLogger("w.1.2") is logging.getLogger("w.1.2"))


main()
