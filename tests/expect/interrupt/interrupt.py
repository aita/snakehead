# expect: KeyboardInterrupt
# expect-not: AssertionError
"""KeyboardInterrupt at the safe points (SPEC.md 4.6): a loop's back edge and the entry of a function on a cycle of calls,
from SIGINT (the stand-alone program's handler), a host's request and a host's poll callback;
each request raises once, and the last one, uncaught, ends the program as CPython's ends."""
from collections.abc import Iterator

from interrupter import pending, poll_after, request, send_sigint


def down(n: int) -> int:
    # on a cycle of calls: its entry is a safe point (a function on none has no check there)
    if n == 0:
        return 0
    return down(n - 1)


def evens() -> Iterator[int]:
    i = 0
    while True:
        yield i
        i += 2


def main() -> None:
    caught: list[str] = []
    # SIGINT in a loop: delivered at the next back edge, after the rest of the body
    n = 0
    try:
        while True:
            n += 1
            if n == 1000:
                send_sigint()
    except KeyboardInterrupt as e:
        assert n == 1000
        assert str(e) == ""
        caught.append("sigint")
    assert not pending()
    # a request reaches the next entry of a recursive function
    reached = False
    try:
        request()
        assert pending()
        down(2)
        reached = True
    except KeyboardInterrupt:
        caught.append("entry")
    assert not reached
    # each request raises once: a swallowed one is gone
    for k in range(3):
        try:
            request()
            down(1)
        except KeyboardInterrupt:
            caught.append("swallowed")
    # a loop over a generator: its own loop and the caller's are safe points
    got: list[int] = []
    try:
        for v in evens():
            got.append(v)
            if v == 10:
                request()
    except KeyboardInterrupt:
        assert got == [0, 2, 4, 6, 8, 10]
        caught.append("generator")
    # a range loop polls once per block of 4096 steps (strip-mined): a request made at i == 10
    # is delivered when the first block ends
    limit = len(got) * 10000
    last = -1
    try:
        for i in range(limit):
            last = i
            if i == 10:
                request()
    except KeyboardInterrupt:
        assert last == 4095
        caught.append("block")
    # the host's poll callback, checked at every safe point: the fifth is the loop's at i == 4
    poll_after(5)
    total = 0
    j = 0
    try:
        while j < limit:
            total += j
            j += 1
    except KeyboardInterrupt:
        assert total == 6
        caught.append("polled")
    assert caught == ["sigint", "entry", "swallowed", "swallowed", "swallowed", "generator", "block", "polled"]
    print(caught)
    # uncaught: the program ends as interrupted
    request()
    down(3)
    print("not reached")


if __name__ == "__main__":
    main()
