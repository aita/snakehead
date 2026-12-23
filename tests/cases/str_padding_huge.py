# SPDX-License-Identifier: MIT
# Widths near the ends of 64 bits, and past them: no wrap, no endless padding.
def run(k: int, w: int) -> str:
    s = "ab"
    if k == 0: return s.ljust(w)
    if k == 1: return s.rjust(w, "é")
    if k == 2: return s.center(w)
    if k == 3: return s.zfill(w)
    if k == 8: return f"{s:{w}}"
    if k == 9: return f"{5:{w}}"
    if k == 10: return f"{1.5:0{w}}"
    if k == 11: return f"{1.5:.{w}f}"
    if k == 12: return "%*d" % (w, 5)
    if k == 13: return s.expandtabs(w)
    if k == 15: return f"{s:.{w}}"
    if k == 16: return ("a\tb").expandtabs(w)
    if k == 17: return "%.*f" % (w, 1.5)
    return "?"


def main() -> None:
    for w in (-(2**63), -(2**62), -(2**70), 0, 5, 2**62, 2**63 - 1, 2**63 - 40, 2**63, 2**70):
        for k in (0, 1, 2, 3, 8, 9, 10, 11, 12, 13, 15, 16, 17):
            if k == 8 and w < -(2**62):
                continue   # (which of two errors of the spec comes first)
            if k == 12 and w == -(2**63):
                continue   # (its negation has no 64 bits: CPython 3.14.6 pads nothing, 3.14.11 raises)
            try:
                r = run(k, w)
                print(k, w, len(r), r[:20])
            except (OverflowError, MemoryError, ValueError) as e:
                print(k, w, type(e).__name__, str(e))


main()
