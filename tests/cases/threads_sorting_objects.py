# SPDX-License-Identifier: MIT
"""Objects ordered by their __lt__, sorted and searched by several threads at once."""

import threading


class V:
    def __init__(self, n: int) -> None:
        self.n = n

    def __lt__(self, o: "V") -> bool:
        return self.n < o.n


shared = [V((i * 7919) % 101) for i in range(200)]
out: list[int] = [0, 0, 0, 0]


def work(k: int) -> None:
    for _ in range(20):
        ys = sorted(shared)
        out[k] = ys[0].n + max(shared).n + min(shared).n


ts = [threading.Thread(target=work, args=(i,)) for i in range(4)]
for t in ts:
    t.start()
for t in ts:
    t.join()
shared.sort()
print(out, shared[0].n, shared[-1].n)

changing = [V(i % 7) for i in range(50)]


def sorts(k: int) -> None:
    # one list sorted by two threads: each sort ends, or says that the list changed under it
    for _ in range(50):
        try:
            changing.sort(reverse=k == 1)
        except ValueError:
            pass


ps = [threading.Thread(target=sorts, args=(k,)) for k in range(2)]
for t in ps:
    t.start()
for t in ps:
    t.join()
changing.sort()
print(len(changing), changing[0].n, changing[-1].n)
