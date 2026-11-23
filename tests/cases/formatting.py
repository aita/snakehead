"""Format specs with z, # for floats, zero padding with a separator, and fields of their own
(f"{x:{w}.{p}f}", checked when the program runs); % formatting; str.format(); the str methods
beyond the first slice (find and the like within s[start:end], startswith of a tuple,
expandtabs, removeprefix, removesuffix, partition, rpartition, replace with a count, split and
rsplit with maxsplit, splitlines). The last line formats with a spec made when the program
runs that CPython rejects (ValueError)."""
import sys


def noisy(x: int) -> int:
    print("noisy", x)
    return x


def main() -> None:
    n = 1234
    f = 1234.5
    w = 12
    p = 2
    print(f"[{n:08,}] [{n:09,}] [{n:010,}] [{-n:010,}] [{n:07,}] [{n:06,}] [{n:05,}] [{n:010_}] [{n:010_x}] [{255:010_b}]")
    print(f"[{1234567:012,d}] [{f:012,.1f}] [{f:011,.1f}] [{f:010,.1f}] [{-f:012,.2f}] [{0:05,}] [{12:0=8,}] [{12:x=8,}] [{f:012,}]")
    print(f"[{f:012,e}] [{1e20:030,f}] [{12345:+010,}] [{12345: 010,}]")
    print(f"[{-0.0:z.1f}] [{-0.04:z.1f}] [{-0.06:z.1f}] [{-0.0:z}] [{-1e-9:z.3e}] [{-0.0:z%}] [{-0.0001:z.2%}] [{-0.0:+z.1f}]")
    print(f"[{-0.0:zg}] [{-1e-20:z.3g}] [{float('nan'):z}] [{-0.0:z,.1f}] [{-0.0:z08.1f}] [{-0.0:z.0E}]")
    print(f"[{1.0:#}] [{1e16:#}] [{1.5:#g}] [{100.0:#g}] [{1e-5:#g}] [{3.0:#.0f}] [{3.0:#.0e}] [{3.0:#.0%}] [{0.0:#g}]")
    print(f"[{123456789.0:#g}] [{1.0:#.3}] [{1e16:#.3}] [{12.0:#.2}] [{1.5:#.0}] [{float('inf'):#g}] [{2.5:#G}] [{1e-5:#.2G}]")
    print(f"[{1.0:#n}] [{1234.5:#,.0f}] [{12.0:.2}] [{123.0:.3}] [{1.0:.3}] [{0.5:.0}] [{9.99:.2}] [{n:#.2f}]")
    print(f"[{n:{w}}] [{f:{w}.{p}f}] [{'ab':>{w}}] [{'ab':{'^'}{w}}] [{n:{w},}] [{f:{''}}] [{True:{w}}] [{True:{''}}] [{n:{'x'}}]")
    print(f"[{f:{w - 4}.{p + 1}e}] [{-0.0:{'z'}.{p}f}] [{n!r:>{w}}] [{'q'!r:{w}}]")
    print("%d|%5d|%-5d|%05d|%+d|% d|%x|%#x|%#X|%o|%#o" % (42, -42, 42, -42, 5, 5, 255, 255, 255, 8, 8))
    print("%f|%.2f|%10.3f|%-10.3f|%e|%g|%G" % (3.14159, 2.675, -3.14159, 3.0, 12345.678, 1e-5, 1e20))
    print("%s|%10s|%-10s|%.1s|%r|%5r|%c|%%|%d%%" % ("hi", "hi", "hi", "hi", "hi", "a", 65, 50))
    print("%s|%s|%d|%d|%d|%i|%u|%05f|%05s|%+s|%#s" % (1.5, True, True, 3.99, -3.99, 7, 7, float("inf"), "ab", "ab", "a"))
    print("%.0f|%.0f|%#.0f|%f|%05.1f|%x|%5.3s|%-+6d|%0-6d|%#5x|%#05x|%r" % (0.5, 1.5, 1.0, 3, -2.25, -255, "abcdef", 3, 3, 10, 10, 1.5))
    print("%s and %s" % ([1, 2], (3, "x")), "%d items" % n, "%5.1f%%" % 99.5, "%s" % "one", "100%%" % ())
    s = "héllo wörld, héllo"
    print(s.find("llo", 3), s.find("llo", 3, 8), s.find("llo", -5), s.rfind("héllo", 0, 10), s.find("", 18), s.find("", 19))
    print(s.count("l", 3), s.count("l", 3, 5), s.count("", 2, 5), s.count("", 20), s.index("wör", 2), s.rindex("l", 0, -3))
    print(s.startswith("llo", 2), s.startswith("llo", 2, 4), s.endswith("wör", 0, 9), s.startswith("", 18), s.startswith("", 19))
    print(s.startswith(("x", "hé")), s.endswith(("lo", "zz")), "abc".startswith(("b", "c")))
    print(repr("a\tbc\td\n\tx\r1234\t5".expandtabs()), repr("a\tb".expandtabs(4)), repr("\tx".expandtabs(0)), repr("ab\tc".expandtabs(-1)))
    print("prefix-body".removeprefix("prefix-"), "body.py".removesuffix(".py"), "x".removesuffix(""), "x".removeprefix("y"))
    print(s.partition(", "), s.partition("#"), s.rpartition("héllo"), s.rpartition("#"))
    print("a-b-c-d".replace("-", "+", 2), "ab".replace("", "-", 2), "ab".replace("", "-", 5), "aaa".replace("a", "b", 0), "ab".replace("", "-", -1))
    print("a,b,c,d".split(",", 2), "a,b,c,d".rsplit(",", 2), "a,,b".rsplit(","), "  a b  c  ".split(None, 1), "  a b  c  ".rsplit(None, 1))
    print("  a b  c  ".rsplit(), "a b c".split(maxsplit=1), "a b c".rsplit(maxsplit=0), "x--y--z".split(sep="--", maxsplit=1), "".rsplit(","))
    print("one\ntwo\r\nthree\rfour\x0bfive\x85six seven\n".splitlines(), "a\n\nb\r\n".splitlines(True), "".splitlines(), "x".splitlines(keepends=True))
    print("a\tb".expandtabs(tabsize=2), "a b".replace("a", "c", count=1) if len(s) > 100 else "skip")
    print("{} and {}".format(n, "x"), "{1}{0}{1}".format("a", "b"), "{x}-{y}".format(x=1, y=2.5), "{{literal}} {}".format(n))
    print("{:>8}|{:<6.2f}|{:^7}|{!r}|{:,}".format("r", 3.14159, "mid", "q", 1234567), "{0:{1}}|{0:>{1}}".format(n, 6))
    print("{:{}.{}f}".format(2.71828, 8, 3), "{n:#x} {n:08b}".format(n=255), "{}".format([1, 2]))
    print("{} {} {}".format(noisy(1), noisy(2), noisy(3)), "{1} {0}".format(noisy(4), noisy(5)), "{a}{b}".format(b=noisy(6), a=noisy(7)))
    print("%s=%d" % ("k", 7), "{0}{0}".format(noisy(8)))
    code = "q" if len(sys.argv) > 0 else "d"
    print(f"{n:{code}}")


if __name__ == "__main__":
    main()
