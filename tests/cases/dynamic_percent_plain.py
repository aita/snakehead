# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""str % of plain values and of those beside them: strs, ints, floats and bools for %s and %d, too many and too few, long ones."""


class Shown:
    def __str__(self):
        return "shown"


def of(text, args):
    try:
        return text % args
    except (TypeError, ValueError) as e:
        return type(e).__name__ + ": " + str(e)


big = 2**70
for text in ("%s", "%d", "%s-%d", "%d%%", "%%", "", "plain", "a%sb%sc", "%", "%s %", "%x", "%5d", "%s\u00e9%s", "%-3s|"):
    print(repr(text), [of(text, a) for a in (1, "x", (1,), ("x",), (1, 2), ("x", 2), (), 1.5, True, None, big, (big, "\u4e2d"), [1], {"a": 1}, Shown(), ("%s", "%d"), (-5, -(2**62)))])
print(len("%s,%s" % ("a" * 300, "b" * 300)), "%s" % ("c" * 511,) == "c" * 511, "%s" % ("d" * 512,) == "d" * 512, len("%s" % "e" * 600))
print("%(a)s %(b)d" % {"a": "x", "b": 2}, "100%%" % (), ("%s" % "\ud800").encode("utf-8", "surrogatepass"))
