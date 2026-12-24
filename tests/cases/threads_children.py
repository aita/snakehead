"""Children that several threads start, talk to and wait for at once: each has its own, and one is waited
for by them all."""

import subprocess
import threading
from subprocess import PIPE, Popen


class Runs(threading.Thread):
    def __init__(self, who: int) -> None:
        super().__init__()
        self.who = who
        self.right = 0

    def run(self) -> None:
        for i in range(25):
            text = f"{self.who} {i}\n" * 50
            with Popen(["cat"], stdin=PIPE, stdout=PIPE, stderr=PIPE, text=True) as p:
                out, err = p.communicate(text)
                self.right += out == text and err == ""
            self.right += subprocess.call(["sh", "-c", f"exit {i}"]) == i


class Waits(threading.Thread):
    def __init__(self, child: Popen[bytes]) -> None:
        super().__init__()
        self.child = child
        self.code = -100

    def run(self) -> None:
        self.code = self.child.wait()


def garbage(turns: int) -> int:
    kept: list[list[int]] = []
    n = 0
    for i in range(turns):
        kept.append([i, i + 1])
        if len(kept) > 100:
            n += len(kept)
            kept = []
    return n


def main() -> None:
    threads = [Runs(k) for k in range(4)]
    for t in threads:
        t.start()
    print(garbage(20_000))
    for t in threads:
        t.join()
    print([t.right for t in threads])
    child = Popen(["sh", "-c", "sleep 0.2; exit 5"])
    waits = [Waits(child) for _ in range(4)]
    for w in waits:
        w.start()
    print(garbage(20_000))
    for w in waits:
        w.join()
    print([w.code for w in waits], child.returncode)


main()
