# SPDX-License-Identifier: MIT
# The same as own_private_names.py, where threads are: CPython's own private name (queue.Queue._put), which a program's method
# replaces, beside a class for which that name is ours alone (io.FileIO), and the fields that threads.hpp finds by their names
import io
import os
import queue
import threading


class Numbers(queue.Queue[int]):
    def _put(self, item: int) -> None:
        super()._put(item + 1)


class File(io.FileIO):
    def _put(self) -> str:
        return "mine"


class Worker(threading.Thread):
    def __init__(self) -> None:
        super().__init__()
        self._done = "not yet"

    def run(self) -> None:
        self._done = "done"


def main() -> None:
    q = Numbers()
    q.put(1)
    print(q.get())

    f = File("own_private_names.txt", "w")
    print(f.write(b"abc"), f._put())
    f.close()
    with open("own_private_names.txt") as g:
        print(g.read())
    os.remove("own_private_names.txt")

    w = Worker()
    print(w._done)
    w.start()
    w.join()
    print(w._done, w.is_alive())


main()
