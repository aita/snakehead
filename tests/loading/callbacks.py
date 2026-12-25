"""Functions of a loaded module that typed code of the program calls (tests/loading_test.py)."""
import importlib
import sys

import typed

sys.path.insert(0, sys.argv[1])
events = typed.Events()
c = importlib.import_module("calls").register(events)
for name in ["shout", "lambda", "method", "same", "fails"]:
    try:
        print(name, events.run(name, "some text"))
    except IndexError as e:
        print(name, "IndexError", e)
print(events.counted(3), events.counted(4), c.n)
p = events.move(typed.Point(1, "ab"), 2)
print(p.x, p.name, isinstance(p, typed.Point))
kept = [events.run("lambda", str(i)) for i in range(20000)]
print(len(kept), kept[-1])
