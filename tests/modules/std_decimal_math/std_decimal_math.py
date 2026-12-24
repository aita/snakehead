# decimal: sqrt, exp, ln, log10, powers and format specifications, against CPython's C decimal (results, flags).
from decimal import *

MODES = [ROUND_CEILING, ROUND_FLOOR, ROUND_UP, ROUND_DOWN, ROUND_HALF_UP, ROUND_HALF_DOWN, ROUND_HALF_EVEN, ROUND_05UP]
ROWS: list[tuple[str, str, int, int, int, int, int, bool]] = [
    ('45E+20', '-072935469949048066.591000859544505506', 5, 3, -6, 9, 0, True),
    ('8.E-40', '8.E-40', 3, 7, -20, 20, 1, False),
    ('-0555.', '-204154015997900083235', 3, 2, -20, 20, 0, True),
    ('9E+12', '9E+12', 5, 1, -6, 9, 0, False),
    ('7E+9', '-743007369935E-27', 9, 7, -6, 9, 0, False),
    ('-9226', '-6.48E+28', 1, 0, -20, 20, 0, False),
    ('-958.0739401', '-084072E-9', 2, 2, -20, 20, 1, False),
    ('01E-26', 'sNaN', 5, 0, -999999, 999999, 0, False),
    ('-09E+7', '-091998', 2, 0, -6, 9, 0, False),
    ('.04', '290', 2, 1, -6, 9, 1, False),
    ('-54.', '-.0', 5, 2, -20, 20, 1, False),
    ('-8790E-16', '-11.55847', 2, 0, -999999, 999999, 1, False),
    ('76E+10', '-.0', 28, 3, -20, 20, 0, False),
    ('-370804593999062582E-11', '-23488949084053950950425104141424516344E-3', 2, 0, -6, 9, 0, False),
    ('-909943514920399616E-22', '-34315.94028', 3, 5, -20, 20, 0, False),
    ('-85125998150400010913165730455193', '34793429.519009', 1, 0, -20, 20, 0, False),
    ('-.5E+3', '304604175864.0905945E+0', 2, 5, -6, 9, 1, False),
    ('-79.', '-79.', 2, 0, -999999, 999999, 0, False),
    ('-457', '6E-6', 9, 1, -20, 20, 0, False),
    ('-3E-7', '-9148.399E-6', 3, 4, -6, 9, 1, False),
    ('-191E-39', '-191E-39', 28, 2, -999999, 999999, 0, False),
    ('-57569684878498866913464', '4E-2', 5, 4, -20, 20, 0, False),
    ('0E+5', '-78E+5', 2, 3, -999999, 999999, 0, False),
    ('-848992455409644292422963E+0', '-.9', 28, 7, -20, 20, 0, False),
    ('7', '-75100559202047408003246449498588101301', 1, 5, -999999, 999999, 0, False),
    ('984.0E+11', '-3.3', 9, 7, -999999, 999999, 0, False),
    ('-05486945550250459008455.752491605491426', '-4530', 5, 3, -999999, 999999, 1, False),
    ('-97404558.994784006009', '-1205.249', 5, 5, -20, 20, 0, False),
    ('220212008009.05', '78E-34', 5, 3, -999999, 999999, 0, False),
    ('45055.71432690967477', '823.712380134054358E-1', 28, 0, -20, 20, 0, True),
    ('806358', '986E+16', 1, 1, -999999, 999999, 0, False),
    ('45E+20', '-072935469949048066.591000859544505506', 5, 3, -6, 9, 0, True),
    ('-700323557536', '026440036.44514E+4', 9, 3, -6, 9, 0, False),
    ('8.E-40', '8.E-40', 3, 7, -20, 20, 1, False),
    ('996342405559.251438310E-3', '-3622.E-27', 1, 4, -6, 9, 0, False),
    ('.5', '-.9398904984286972E+3', 28, 5, -999999, 999999, 0, True),
    ('-239390092599655', '-859', 5, 0, -6, 9, 0, True),
    ('-50', '-82591855045990252417830545052E+40', 2, 3, -999999, 999999, 0, False),
    ('90794074E+1', '-7512.E-1', 3, 0, -20, 20, 0, False),
    ('-9568999256400943526.108559011452568090369', '25599454', 9, 3, -6, 9, 0, False),
    ('8E-2', '0E-3', 5, 3, -20, 20, 0, False),
    ('08E-9', '.2E-3', 5, 2, -999999, 999999, 0, False),
]


def show(ctx: Context) -> str:
    out = repr(ctx)
    return out[out.index("flags="):out.index(", traps=")]


def one(a: Decimal, b: Decimal, op: int, ctx: Context) -> str:
    if op == 0:
        return str(a.sqrt())
    if op == 1:
        return str(a.exp())
    if op == 2:
        return str(a.ln())
    if op == 3:
        return str(a.log10())
    if op == 4:
        return str(a ** b)
    if op == 5:
        return str(a ** 2) + " " + str(a ** 3) + " " + str(a ** -1) + " " + (str(2 ** a) if abs(a) < 1000 else "0")
    if op == 6:
        return str(a ** Decimal("0.5")) + " " + str(a ** Decimal("-0.25"))
    if op == 7:
        return format(a, "") + " " + f"{a:.2f} {a:e} {a:.3g} {a:G} {a:012.4f} {a:+,.1f}"
    if op == 8:
        return f"[{a:>20.5}][{a:<15.0f}][{a:^14,}][{a:*=12}][{a:z.3f}][{a:#.0f}][{a:.3%}][{a:_.4e}][{a:n}][{a: }]"
    if op == 9:
        return str(ctx.power(a, b))
    return str(ctx.power(Decimal(7), Decimal(5), Decimal(13))) + str(ctx.sqrt(a)) + str(ctx.ln(a))


def main() -> None:
    for n, row in enumerate(ROWS):
        x, y, prec, mode, lo, hi, clamp, trap = row
        with localcontext(prec=prec, rounding=MODES[mode], Emin=lo, Emax=hi, clamp=clamp) as ctx:
            if trap:
                ctx.traps[Inexact] = True
                ctx.traps[Rounded] = True
                ctx.traps[Subnormal] = True
                ctx.traps[Clamped] = True
            for op in range(11):
                ctx.clear_flags()
                try:
                    a = Decimal(x)
                    b = Decimal(y)
                    text = one(a, b, op, ctx)
                except (ArithmeticError, ValueError, TypeError) as e:
                    text = type(e).__name__
                    if not (isinstance(e, ValueError) or isinstance(e, TypeError)) and op >= 0:
                        text += " " + str(e)
                print(n, op, text, show(ctx))


main()
