# SPDX-License-Identifier: MIT
"""duum without a window: measure.py runs it under every engine.

    replay.py WAD play FRAMES     the input script on E1M1
    replay.py WAD views           six still views of each level
    replay.py WAD bench FRAMES    the input script, timed: "N frames in S s"

A line of `play` and `views` is: the frame, the CRC-32 of its pixels, the CRC-32 of the state's text.
"""

import math
import sys
import time
import zlib

import uno
from duum import engine
from duum.raster import Canvas
from script import EVENTS, SCRIPT

WIDTH, HEIGHT = 320, 200


def thing_text(t):
    return "%r %r %r %d %s %s %d %r %d %r %d %r %d %r" % (
        t[0], t[1], t[2], t[3], t[4].decode(), t[5].decode(), t[8], float(t[9]), t[10],
        t[11], t[12], t[13], t[14], t[15])


def state_text(app, cv):
    """Everything that decides what happens next, in a form that a typed engine can write too."""
    out = ["%r %r %r %d %d %d %d %d %r %r %r %s" % (
        app.px, app.py, app.pa, app.health, app.armor, app.weapon, app.keys, app.rng, app.now,
        app.bob, app.bobamp, app.level)]
    out.append(" ".join(str(n) for n in app.ammo + app.maxammo + sorted(app.owned)))
    for t in app.things_live:
        out.append(thing_text(t))
    for m in app.movers:
        out.append("%s %d %d %r %r" % (m.kind, m.si, m.phase, m.wait, float(m.target)))
    for f in app.fx:
        out.append("%r %r %r %s %s %r" % (float(f[0]), float(f[1]), float(f[2]), f[3].decode(),
                                          f[4].decode(), f[5]))
    for p in app.proj:
        out.append("%r %r %r %r %r %s %r %d %d" % (p[0], p[1], float(p[2]), p[3], p[4],
                                                   p[5].decode(), p[6], p[7], p[8]))
    for s in app.lvl.sectors:
        out.append("%r %r" % (float(s[0]), float(s[1])))
    for sound in uno.sounds:
        out.append("%d %d %d" % sound)
    for text in cv.texts:
        out.append("%d %d %s %d" % text)
    return "\n".join(out)


def start():
    uno.mount(sys.argv[1])
    cv = Canvas(WIDTH, HEIGHT)
    app = engine.Duum()
    app.build(cv)
    if app.err:
        sys.exit(app.err)
    return app, cv


def play(frames, checksums):
    app, cv = start()
    masks = [mask for count, mask in SCRIPT for _ in range(count)]
    began = time.perf_counter()
    for n in range(frames):
        uno.step(2, masks[n])
        for frame, uni, scan in EVENTS:
            if frame == n:
                app.key(uni, scan, False)
        if app.tick():
            app.draw(cv)
        if checksums:
            print("%04d %08x %08x" % (n, zlib.crc32(cv.buf), zlib.crc32(state_text(app, cv).encode())))
    if not checksums:
        print("%d frames in %.3f s" % (frames, time.perf_counter() - began))


def views():
    app, cv = start()
    for level in ["E1M%d" % n for n in range(1, 10)]:
        app.rng = 0x29A5D1  # each level on its own
        app.load_level(level)
        px, py, angle = app.lvl.player_start()
        spots = [(px, py, (angle + a) % 360) for a in (0, 90, 180, 270)]
        spots += [(x, y, a) for x, y, a, kind, _ in app.lvl.things if kind == 11][:2]
        for i, (x, y, a) in enumerate(spots):
            app.px, app.py, app.pa = float(x), float(y), math.radians(a)
            app.psec_i = app.point_secidx(x, y)
            app.render()
            app.draw(cv)
            print("%s/%d %08x %08x" % (level, i, zlib.crc32(cv.buf),
                                       zlib.crc32(state_text(app, cv).encode())))


def main():
    if sys.argv[2] == "views":
        views()
    else:
        play(int(sys.argv[3]), sys.argv[2] == "play")


if __name__ == "__main__":
    main()
