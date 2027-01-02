# SPDX-License-Identifier: MIT
# snakehead: mode=python
import kinds  # a typed module, whose Enums dynamic code holds, passes and gets back
from kinds import Color, Level, Tag, Own, Box, all_colors, pair, count, opt, level, tag, text, is_color, back, apply
c = Color.RED
b = Box(Color.BLUE)
b2 = Box(c, Level.HIGH, Color.BLUE)
def hinted(c: Color, n: Level) -> Color:
    return c.mix(Color.BLUE, 2) if n == 1 else c
def kw(color): return Box(color=color).color
class Holder:
    def __init__(self, c): self.c = c
    def __eq__(self, o): return self.c is o.c
class E2(Exception): pass
def raising():
    try: raise E2(Color.RED)
    except E2 as e: return e.args[0] is Color.RED
f = kinds.opt
g = b.paint
k = kinds.Color
lvl = Level.HIGH
tests = [
    lambda: (c.shout(), c.low, Color.first() is c, c.mix(Color.BLUE), c.mix(Color.BLUE, times=2) is Color.BLUE),
    lambda: (b.color, b.color is Color.BLUE, b.level, b.level is Level.LOW, b.maybe),
    lambda: (b2.color is c, b2.maybe is Color.BLUE, b2),
    lambda: (b.paint(Color.RED), b.color is c, b.paint(c)),
    lambda: (all_colors(), all_colors()[1] is c, [x for x in all_colors()], Color.BLUE in all_colors()),
    lambda: (pair(), pair()[0] is Color.BLUE),
    lambda: (count([c, Color.BLUE, c]), count(all_colors()), count([])),
    lambda: (opt(c) is Color.BLUE, opt(Color.BLUE), opt(None)),
    lambda: (f(c) is Color.BLUE, f(None), g(c)),
    lambda: (level(lvl), level(Level.LOW), lvl + 1, lvl == 5, [0] * 6 == [0] * 6, isinstance(lvl, int), isinstance(lvl, Level)),
    lambda: (tag(Tag.A), text(Tag.B), Tag.A + "x", Tag.B.upper(), Tag.A == "a", f"{Tag.B}"),
    lambda: (str(Own.X), repr(Own.X), f"{Own.Y}", str(k.RED), repr(k.BLUE)),
    lambda: (is_color(c), is_color(1), is_color(Level.LOW), back(c), back(Color.BLUE), back("x")),
    lambda: (apply({"c": Color.BLUE}), apply({"c": c}), apply({"c": 2})),
    lambda: (hinted(c, Level.LOW), hinted(c, Level.HIGH), hinted(c, Level.LOW) is Color.BLUE),
    lambda: kw(c) is c,
    lambda: Holder(c) == Holder(k["RED"]),
    lambda: raising(),
    lambda: (k(1) is c, k["BLUE"], len(k), [m.name for m in k], list(k), k.ROT is c),
    lambda: ({c: 1}[Color.RED], {Color.RED, k.RED, Color.BLUE} == {Color.BLUE, c}, hash(c) == hash(k(1))),
    lambda: (type(c), type(c) is Color, type(c) is k, type(b.color).__name__, Color.__name__),
    lambda: (c == 1, c != Color.BLUE, c == Color.RED, c is None, Level.LOW == Color.RED),
    lambda: sorted(Color, key=lambda x: -x.value),
    lambda: (getattr(b, "color") is Color.RED, hasattr(c, "shout"), getattr(c, "low")),
    lambda: setattr(b, "color", Color.BLUE) or b.color,
    lambda: (c < Color.BLUE),
    lambda: Color(7),
    lambda: Level(7),
    lambda: (c.__class__ is Color, isinstance(c, (int, Color))),
    lambda: Color.GREEN,
    lambda: {"x": c, "y": [c, (c, 1)]},
    lambda: max(Level), 
    lambda: (sum(Level), [10, 20][Level.LOW], {5: "five"}[lvl]),
]
def m(v):
    match v:
        case Color.RED: return "r"
        case kinds.Tag.A: return "tag a"
        case Level.HIGH: return "high"
        case Color(): return "color"
        case Box(color=Color.BLUE): return "blue box"
        case [Color.RED, x]: return ("list", x)
        case _: return "?"
print([m(v) for v in (c, Tag.A, "a", lvl, 5, Color.BLUE, Box(Color.BLUE), Box(c), [c, 2], 3)])
for i, t in enumerate(tests):
    try: print(i, t())
    except Exception as e: print(i, type(e).__name__, e)
