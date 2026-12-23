# A format spec made when the program runs: what it formats, and what CPython says of one
# it rejects (in the order in which CPython looks).


def big(k: int) -> int:
    return (1 << 70) + k


def main() -> None:
    specs = [
        "", "d", "n", ".3", ".3f", ",", "_", ",_", "_,", ",,", "_x", ",x", ",n", "_n", "c", "+c", "#c", ".2c",
        ".", ".f", ".,", "._f", ".6_f", ".6,f", ".,_f", ".9_e", "012.4_f", "_.6_f", ",.6,g", ".6_n", ".6_%", ".6_d",
        "z", "z.0f", "zd", "z.2d", ".2zd", "+", " ", "#", "=8", "<8", "*^9", "é>6", "+s", " s", "#s", "zs", "=6s",
        "y", "\u00e9", " \n", "ss", "10y2", "99999999999999999999", ".99999999999999999999f", "é", "0=+8", "08", "-08",
        "x", "#x", "#_b", "#010x", "X", "o", "e", ".0%", "#,.3%",
    ]
    for spec in specs:
        out: list[str] = []
        try:
            out.append(format(-1234567, spec))
        except (ValueError, OverflowError) as e:
            out.append(str(e))
        try:
            out.append(format(big(5), spec))
        except (ValueError, OverflowError) as e:
            out.append(str(e))
        try:
            out.append(format(True, spec))
        except (ValueError, OverflowError) as e:
            out.append(str(e))
        try:
            out.append(format(-1234.56789012, spec))
        except (ValueError, OverflowError) as e:
            out.append(str(e))
        try:
            out.append(f"{1.797e308:{spec}}"[:40])
        except (ValueError, OverflowError) as e:
            out.append(str(e))
        try:
            out.append(format("héy", spec))
        except (ValueError, OverflowError) as e:
            out.append(str(e))
        print(repr(spec))
        for line in out:
            print("   ", repr(line))
    print(f"{1234.56789012:.7_f} {0.5:.,f} {12345.678:,.5,f}")


main()
