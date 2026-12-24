# SPDX-License-Identifier: MIT
"""ThreadPoolExecutor and its Futures: results, exceptions, cancelling, timeouts, callbacks, wait() and as_completed()."""
from __future__ import annotations

import threading
import time
from concurrent.futures import (ALL_COMPLETED, FIRST_EXCEPTION, CancelledError, Future, InvalidStateError, ThreadPoolExecutor, TimeoutError,
                                as_completed, wait)


def slow(ev: threading.Event) -> int:
    ev.wait()
    return 5


def boom() -> int:
    raise KeyError("k")


def main() -> None:
    ev = threading.Event()
    ex = ThreadPoolExecutor(1, thread_name_prefix="w")
    a = ex.submit(slow, ev)
    b = ex.submit(slow, ev)
    log: list[str] = []
    b.add_done_callback(lambda f: log.append("b cancelled " + str(f.cancelled())))
    a.add_done_callback(lambda f: log.append("a done " + str(f.result())))
    print(b.cancel(), b.cancel(), b.cancelled(), b.done(), b.running(), log)
    try:
        b.result()
    except CancelledError as e:
        print("cancelled", repr(e))
    try:
        a.result(timeout=0.01)
    except TimeoutError as e:
        print("timeout", repr(e), str(e) == "")
    try:
        for f in as_completed([a, b, a], timeout=0.05):
            print("one", f is b)
    except TimeoutError as e:
        print(e)
    ev.set()
    print(a.result(), a.cancel(), a.exception())
    done, rest = wait([a, b], return_when=ALL_COMPLETED)
    print(len(done), len(rest))
    c = ex.submit(boom)
    print(repr(c.exception()))
    d, r = wait([c, a], return_when=FIRST_EXCEPTION)
    print(len(d) >= 1, len(d) + len(r))
    try:
        wait([ex.submit(time.sleep, 0.05)], return_when="X")
    except ValueError as e:
        print(e)
    g: Future[int] = Future()
    g.set_result(3)
    try:
        g.set_result(4)
    except InvalidStateError as e:
        print(str(e)[:20])
    print(log)
    try:
        ThreadPoolExecutor(0)
    except ValueError as e:
        print(e)
    print("end")

if __name__ == "__main__":
    main()
