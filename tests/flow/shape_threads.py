# SPDX-License-Identifier: MIT
# One of the programs the flow of types was reviewed with: no hints, and no type may be outside a set (flow_test.py).
import threading
out = []
lock = threading.Lock()
def work(v, n):
    with lock:
        out.append(v * n)
work(1, 2)
ts = [threading.Thread(target=work, args=(v, 2)) for v in ["a", 2.5, [0], True]]
for t in ts:
    t.start()
for t in ts:
    t.join()
t2 = threading.Thread(target=work, args=((1,), 2))
t2.start()
t2.join()
print(sorted(repr(x) for x in out))
