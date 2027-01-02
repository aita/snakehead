# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""Dynamic code of a program with threads sets a typed object's fields that were not set yet."""
import threading
from tm import Node
def show(o, f):
    try: return getattr(o, f)
    except AttributeError as e: return str(e)
def work(o):
    setattr(o, "name", "w")
    setattr(o, "next", Node(5))
    o.n = 9
    o.at = 4
    o.kids = [1, 2]
a = Node(1)
print(show(a, "name"), hasattr(a, "next"))
t = threading.Thread(target=work, args=(a,))
t.start(); t.join()
print(a.name, a.next.n, a.n, a.at, a.kids)
