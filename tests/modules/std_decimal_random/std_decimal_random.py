# decimal: random operations in every rounding mode, against CPython's C decimal (results, flags, what is raised).
from decimal import *

MODES = [ROUND_CEILING, ROUND_FLOOR, ROUND_UP, ROUND_DOWN, ROUND_HALF_UP, ROUND_HALF_DOWN, ROUND_HALF_EVEN, ROUND_05UP]
ROWS: list[tuple[str, str, int, int, int, int, int, bool]] = [
    ('989020648.037947148055994000694E-8', '-0', 5, 2, -6, 9, 0, False),
    ('139.0', '941905294E+4', 28, 3, -999999, 999999, 0, False),
    ('-00469817943070522582', '-00469817943070522582', 28, 4, -999999, 999999, 0, False),
    ('.18', '-19E-12', 5, 0, -6, 9, 0, True),
    ('-9988901', 'sNaN', 2, 3, -6, 9, 0, False),
    ('-5.464952050498590', '60E+2', 5, 1, -6, 9, 0, False),
    ('-0.044E-32', '85', 1, 1, -999999, 999999, 0, False),
    ('-501540105', '91944864253.198991196757194024E+3', 9, 4, -6, 9, 0, False),
    ('88.', '-45533445692095853909225029175904594019E+11', 3, 1, -6, 9, 0, False),
    ('-692515046', '-.0', 5, 6, -6, 9, 0, False),
    ('-4', '-4', 9, 1, -6, 9, 1, False),
    ('-220E+13', '532.650537E+26', 2, 1, -999999, 999999, 1, False),
    ('-12E+25', '4.85', 2, 3, -6, 9, 0, False),
    ('Infinity', '.8', 9, 3, -6, 9, 0, False),
    ('-20944.2', '-9519', 1, 1, -20, 20, 0, False),
    ('-52517443.E-12', '447E+1', 9, 2, -6, 9, 0, False),
    ('404', '3.8E+9', 5, 7, -6, 9, 0, False),
    ('-990094295640', '0', 3, 1, -999999, 999999, 0, False),
    ('344846513395.0399925898902090998E-12', '564026', 28, 7, -999999, 999999, 1, False),
    ('-04E-6', '-04E-6', 5, 1, -20, 20, 0, False),
    ('95622', '-0', 9, 1, -999999, 999999, 0, True),
    ('59429.665494576', '58340.349551298451059E-11', 5, 2, -6, 9, 0, False),
    ('-06212290047799999088', '-06212290047799999088', 3, 6, -6, 9, 1, False),
    ('-76E+12', '92.E-3', 1, 7, -999999, 999999, 0, False),
    ('-79.9E-2', '0508304E+10', 3, 7, -20, 20, 0, False),
    ('3E+9', '411', 1, 4, -6, 9, 0, False),
    ('4.40', '-7157584267448949029790283E-2', 9, 7, -999999, 999999, 0, False),
    ('07309406486094315920', '-0.589', 5, 7, -20, 20, 0, False),
    ('44849455305968E-9', '6', 9, 4, -20, 20, 1, False),
    ('76.5E-32', '4145546765462354450E+5', 5, 7, -6, 9, 0, False),
    ('-55E+1', '-3', 9, 6, -999999, 999999, 0, True),
    ('-9245034380708', '42', 3, 7, -6, 9, 0, False),
    ('-3240.5779946453462449302462148009E-26', '-3214E-3', 9, 2, -20, 20, 1, False),
    ('4240739E-5', '-.49000488358398096E-1', 28, 5, -6, 9, 0, False),
    ('154223156668', '532055.0', 2, 5, -20, 20, 1, False),
    ('-9E+2', '-790E-4', 2, 7, -6, 9, 1, True),
    ('2040E-6', '8700', 2, 5, -999999, 999999, 0, False),
    ('-209E-6', '5432E-38', 3, 1, -20, 20, 0, False),
    ('4E-6', '-2169150E-6', 9, 3, -20, 20, 0, False),
    ('-40354491350502589393109495919', '5068.0', 9, 3, -999999, 999999, 0, False),
    ('.6327', '-1019.', 1, 7, -20, 20, 0, False),
    ('678', '-17618853553809055', 2, 0, -20, 20, 0, False),
    ('-4.', '-13E-8', 28, 4, -999999, 999999, 1, True),
    ('030911271', '-083514097', 9, 7, -999999, 999999, 0, False),
    ('58E-18', '-35', 1, 4, -20, 20, 0, False),
    ('69194E-4', '-5023', 1, 2, -999999, 999999, 0, False),
    ('445.858E+5', '-849565875', 9, 5, -999999, 999999, 0, False),
    ('0.0E+2', '2.', 28, 1, -20, 20, 0, False),
    ('8.E+14', '8.E+14', 2, 6, -999999, 999999, 1, False),
    ('504040201445639553.9275989415431838519943', '6E-3', 2, 7, -999999, 999999, 0, False),
    ('.439', '.439', 1, 2, -6, 9, 0, False),
    ('489', '-45E+17', 9, 7, -20, 20, 0, False),
    ('.94E-3', '-22097.E+1', 9, 7, -20, 20, 0, False),
    ('-855951088.06', '0.7', 9, 6, -999999, 999999, 0, False),
    ('-09E+20', '-09E+20', 28, 3, -6, 9, 1, False),
    ('5.4E+3', '5.4E+3', 28, 5, -20, 20, 1, False),
    ('4E+13', '-07752394524105', 5, 0, -20, 20, 0, False),
    ('883E+0', '-930665600E+25', 3, 0, -6, 9, 0, False),
    ('-40E+27', '4391490603950.086419E-6', 5, 4, -6, 9, 0, False),
    ('890599415666963993959824509774', '-0', 9, 7, -6, 9, 0, False),
]


def show(ctx: Context) -> str:
    out = repr(ctx)
    return out[out.index("flags="):out.index(", traps=")]


def one(a: Decimal, b: Decimal, op: int, ctx: Context) -> str:
    if op == 0:
        return str(a + b)
    if op == 1:
        return str(a - b)
    if op == 2:
        return str(a * b)
    if op == 3:
        return str(a / b)
    if op == 4:
        return str(a // b)
    if op == 5:
        return str(a % b)
    if op == 6:
        q, m = divmod(a, b)
        return str(q) + " " + str(m)
    if op == 7:
        return str(a.quantize(b))
    if op == 8:
        return str(a.compare(b)) + " " + str(a.compare_total(b))
    if op == 9:
        return str(a == b) + str(a < b) + str(a <= b) + str(a > b) + str(a >= b) + str(a != b)
    if op == 10:
        return str(-a) + " " + str(+a) + " " + str(abs(a))
    if op == 11:
        return str(a.normalize()) + " " + str(a.to_integral_value()) + " " + str(a.to_integral_exact())
    if op == 12:
        return str(a.max(b)) + " " + str(a.min(b)) + " " + str(a.adjusted()) + " " + str(a.same_quantum(b))
    if op == 13:
        return a.to_eng_string() + " " + repr(a) + " " + str(ctx.create_decimal(str(a)))
    if op == 14:
        return str(hash(a)) + " " + str(int(a))
    if op == 15:
        return str(a.as_integer_ratio()) + " " + str(float(a))
    if op == 16:
        return str(round(a)) + " " + str(round(a, 2)) + " " + str(round(a, -2))
    return str(bool(a)) + str(a.is_finite()) + str(a.is_nan()) + str(a.is_zero()) + str(a.is_signed()) + str(sorted([a, b, Decimal(1)]))


def main() -> None:
    for n, row in enumerate(ROWS):
        x, y, prec, mode, lo, hi, clamp, trap = row
        with localcontext(prec=prec, rounding=MODES[mode], Emin=lo, Emax=hi, clamp=clamp) as ctx:
            if trap:
                ctx.traps[Inexact] = True
                ctx.traps[Rounded] = True
                ctx.traps[Subnormal] = True
                ctx.traps[Clamped] = True
            for op in range(18):
                ctx.clear_flags()
                try:
                    a = Decimal(x)
                    b = Decimal(y)
                    text = one(a, b, op, ctx)
                except (ArithmeticError, ValueError, TypeError) as e:
                    text = type(e).__name__
                    if not (isinstance(e, ValueError) or isinstance(e, TypeError)) and op != 14:
                        text += " " + str(e)
                print(n, op, text, show(ctx))


main()
