"""A nan prints without a minus sign whatever its sign bit (CPython), in every float format:
f with a precision, e, g, %, str, repr, with a width, the + and space flags, and z. The + and
space flags still apply to a nan."""
import math

inf = float("inf")
neg = inf - inf   # x86 gives this nan the sign bit
pos = float("nan")
neg2 = math.copysign(pos, -1.0)

for x in (neg, pos, neg2, -inf):
    print(f"{x:.2f}", f"{x:.0f}", f"{x:.30f}", f"{x:f}", f"{x:.3F}")
    print(f"{x:.2e}", f"{x:e}", f"{x:.2g}", f"{x:g}", f"{x:%}", f"{x:.1%}", f"{x}", f"{x!r}")
    print(f"{x:10.2f}|{x:<10.2f}|{x:^10.2f}|{x:+.2f}|{x: .2f}|{x:z.2f}|{x:+z.2f}|{x:010.2f}")
    print(f"{x:+f}|{x: f}|{x:+e}|{x:+g}|{x:+10.1%}|{x:z}|{x:+}")
    print("%.2f" % x, "%f" % x, "%.0f" % x, "%e" % x, "%g" % x, "%10.2f" % x, "%+.2f" % x, "% .2f" % x)
    print(format(x, ".3f"), format(x, ""), str(x), repr(x), round(x, 2), str(x) + "!")
