# SPDX-License-Identifier: MIT
# snakehead: mode=python
import kinds


def attempt(f):
    try:
        print("ok", f())
    except Exception as e:
        print(type(e).__name__, str(e)[:60])


def go(h):
    attempt(lambda: h.colors.append(kinds.Color.BLUE))
    attempt(lambda: h.points.append(kinds.P(3, 4)))
    attempt(lambda: h.maybe.append(5))
    attempt(lambda: h.byt.append(b"x"))
    attempt(lambda: h.tup[0].append(9))
    attempt(lambda: h.tup[1].append(kinds.Color.RED))
    attempt(lambda: h.colors[0])
    attempt(lambda: kinds.Color.RED in h.colors)
    attempt(lambda: h.none)
    attempt(lambda: h.points[-1].y)
    attempt(lambda: h.colors.pop())
    attempt(lambda: h.colors is h.colors)
    attempt(lambda: h.mixed[1])
    attempt(lambda: h.opts[1])
    attempt(lambda: len(h.mixed) + len(h.opts))
    print(h.texts())
    attempt(lambda: h.deep[0].append(8))
    attempt(lambda: h.deep[1])
    print("changes")
    attempt(lambda: h.mixed.append("q"))
    attempt(lambda: h.opts.append(None))
    print(h.texts())


for t in [kinds.H(), 1, "s"]:
    if not isinstance(t, (int, str)):
        go(t)
