# expect: KeyboardInterrupt
# expect-not: AssertionError
"""mmap.close() waits for a thread that comes to no safe point (it is in one long operation of ints), as the thread might be reading
a view that was released: Ctrl+C ends the wait. The map is closed then, and a further close() may wait again."""
import mmap
import threading
import time

from interrupter import send_sigint


def long(begun: threading.Event, ended: list[int]) -> None:
    begun.set()
    ended.append((3 ** 16_000_000) & 7)


def later(begun: threading.Event) -> None:
    begun.wait()
    time.sleep(0.8)
    send_sigint()


def main() -> None:
    m = mmap.mmap(-1, 4096)
    v = memoryview(m)
    ended: list[int] = []
    begun = threading.Event()   # (on a machine with much to do a thread starts late)
    threads = [threading.Thread(target=long, args=(begun, ended)), threading.Thread(target=later, args=(begun,))]
    for t in threads:
        t.start()
    begun.wait()
    time.sleep(0.2)
    v.release()
    caught = False
    try:
        m.close()
    except KeyboardInterrupt:
        caught = True
        assert len(ended) == 0, "the interrupt was taken only once the thread had ended"
    assert caught and m.closed
    m.close()
    assert len(ended) == 1
    for t in threads:
        t.join()
    raise KeyboardInterrupt


main()
