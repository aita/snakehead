# SPDX-License-Identifier: MIT
# snakehead: mode=python
# A host module with a few hints beside code without any: what the hints type goes into names that
# hold other things too, and the host learns the engine's class from the calls alone.
import os

import engine
import host


def text(x):
    out = ["%r" % x]
    for sound in host.sounds:
        out.append("%d %d %d" % sound)
    for sound in [x, 1]:
        out.append("%r" % sound)
    return "\n".join(out)


def show(out, n, p, q):
    for n, p in host.views(2):
        out.append(p)
    for q in host.views(1):
        out.append(q)
    for i, (n, p) in enumerate(host.views(2)):
        out.append((i, n) + p)
    out.append(host.views(1)[0])
    out.append([n, p, q])
    return out


def first(path):
    with open(path, "rb") as f:
        return f.read(1)


app = engine.Engine("e")
host.open_app(app)
host.play(1, 2, 3)
print(text(1.5))
print(text("a"))
print(show(["a"], "x", "y", None))
print(app.has_ticks, app.has_keys, app.name)
names = [os.devnull, 1]
print(first(names[0]))
