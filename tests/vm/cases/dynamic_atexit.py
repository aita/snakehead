# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""atexit: the order, arguments, exceptions, after the threads and before the open generators."""
import atexit, sys, threading, time
def f(*a, **k): print("f", a, k)
atexit.register(f, 1, x=2)
@atexit.register
def g(): print("g")
def bad(): raise ValueError("no")
atexit.register(bad)
class K:
    def m(self): print("m")
    def __call__(self): print("call")
    def __repr__(self): return "<K>"
k = K()
print(atexit.register(k.m) is not None, atexit.register(k) is k)
atexit.register(f, 9); atexit.unregister(f); atexit.register(f, 3)
def late(): print("late"); atexit.register(g)
atexit.register(late)
def q(): raise SystemExit(3)
atexit.register(q)
def th(): time.sleep(0.05); print("thread done")
threading.Thread(target=th).start()
print(atexit._ncallbacks())
def gen():
    try: yield 1
    finally: print("closed")
it = gen(); next(it)
try: atexit.register(3)
except TypeError as e: print(e)
1/0
